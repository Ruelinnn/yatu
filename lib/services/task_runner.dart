/// 把压缩重活放到后台 Isolate 里跑，主线程只负责收进度、保持界面流畅。
library;

import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import '../core/archive_processor.dart';
import '../core/formats.dart';
import '../core/models.dart';
import '../core/preview_sampler.dart';
import '../core/sevenz_io.dart' as sevenz;

/// 后台任务失败：对用户仍只显示简短原因，同时携带后台原始异常文本与堆栈，
/// 由主线程写进运行日志，方便出错时溯源。
class TaskFailureException extends ArchiveFormatException {
  TaskFailureException(
    super.message, {
    this.detail,
    this.remoteStackTrace,
  });

  /// 后台的原始异常类型与消息（可能为空）。
  final String? detail;

  /// 后台 Isolate 里的堆栈文本（可能为空）。
  final String? remoteStackTrace;

  StackTrace? get remoteStack {
    final text = remoteStackTrace;
    if (text == null || text.trim().isEmpty) return null;
    return StackTrace.fromString(text);
  }
}

/// 正在运行的任务句柄。
class TaskHandle {
  TaskHandle._(this.future, this._cancel);

  /// 任务最终结果；失败时以 [ArchiveFormatException] 或 [TaskCancelledException] 结束。
  final Future<ArchiveResult> future;
  final void Function() _cancel;

  /// 请求取消：当前这张图压完后停止，不会写出半成品文件。
  void cancel() => _cancel();
}

/// 7z → zip 转换任务句柄（可看进度、可取消）。
class SevenZipConvertHandle {
  SevenZipConvertHandle._(this.future, this._cancel);

  final Future<int> future;
  final void Function() _cancel;

  void cancel() => _cancel();
}

class TaskRunner {
  const TaskRunner._();

  /// 在后台 Isolate 中处理一个压缩包。
  static TaskHandle run(
    ArchiveJob job, {
    required void Function(TaskProgress progress) onProgress,
  }) {
    final receive = ReceivePort();
    final errorPort = ReceivePort();
    final exitPort = ReceivePort();
    final completer = Completer<ArchiveResult>();
    SendPort? controlPort;
    var cancelRequested = false;
    var finished = false;

    void finish() {
      if (finished) return;
      finished = true;
      receive.close();
      errorPort.close();
      exitPort.close();
    }

    void fail(String message, {String? detail, String? stack}) {
      if (!completer.isCompleted) {
        final remote = (stack == null || stack.trim().isEmpty)
            ? null
            : StackTrace.fromString(stack);
        completer.completeError(
          TaskFailureException(
            message,
            detail: detail,
            remoteStackTrace: stack,
          ),
          remote,
        );
      }
      finish();
    }

    receive.listen((message) {
      if (message is! Map) return;
      switch (message['type']) {
        case 'control':
          controlPort = message['port'] as SendPort;
          if (cancelRequested) controlPort!.send('cancel');
        case 'progress':
          onProgress(message['data'] as TaskProgress);
        case 'done':
          if (!completer.isCompleted) {
            completer.complete(message['data'] as ArchiveResult);
          }
          finish();
        case 'cancelled':
          if (!completer.isCompleted) {
            completer.completeError(const TaskCancelledException());
          }
          finish();
        case 'error':
          if (!completer.isCompleted) {
            final stack = message['stack'] as String?;
            completer.completeError(
              TaskFailureException(
                message['message'] as String? ?? '压缩失败',
                detail: message['detail'] as String?,
                remoteStackTrace: stack,
              ),
              (stack == null || stack.trim().isEmpty)
                  ? null
                  : StackTrace.fromString(stack),
            );
          }
          finish();
      }
    });

    // 后台 Isolate 内部未捕获的异常（isolate 的 onError 通道）。
    errorPort.listen((message) {
      if (finished) return;
      var detail = '未知错误';
      String? stack;
      if (message is List && message.isNotEmpty) {
        detail = '${message.first}';
        if (message.length > 1 && message[1] != null) stack = '${message[1]}';
      } else if (message != null) {
        detail = '$message';
      }
      fail('后台任务出现异常：$detail', detail: detail, stack: stack);
    });

    // 后台 Isolate 退出但没有发回结果（例如被系统因内存不足杀掉）：
    // 不能让界面永远卡在“压缩中”，必须给出明确失败。
    exitPort.listen((_) {
      if (finished) return;
      // 先等一小会儿，确保已发出的 done / error 消息有机会先到。
      Future<void>.delayed(const Duration(milliseconds: 300), () {
        if (!finished) {
          fail('后台任务意外退出（可能是内存不足），请重试，或把目标调大 / 分批处理');
        }
      });
    });

    unawaited(
      Isolate.spawn(
        _workerMain,
        <Object?>[receive.sendPort, job],
        debugName: 'zip_squeezer_worker',
        onError: errorPort.sendPort,
        onExit: exitPort.sendPort,
      ).then<void>(
        (_) {},
        onError: (Object error, StackTrace stack) {
          if (!finished) {
            fail(
              '无法启动后台任务，请重试或重启应用',
              detail: '$error',
              stack: '$stack',
            );
          }
        },
      ),
    );

    return TaskHandle._(
      completer.future,
      () {
        cancelRequested = true;
        controlPort?.send('cancel');
      },
    );
  }

  /// 在后台 Isolate 中扫描压缩包（统计图片张数等）。
  static Future<ArchiveSummary> scan(String path) {
    return Isolate.run(() => scanArchive(path));
  }

  /// 在后台 Isolate 中扫描 7z / cb7 压缩包（只读文件头统计，不解压图片）。
  static Future<ArchiveSummary> scanSevenZip(String path) {
    return Isolate.run(() => sevenz.scanSevenZip(path));
  }

  /// 在后台 Isolate 中把 7z / cb7 解成临时 zip（之后走原有压缩流程）。
  /// 可以看进度，也可以取消。
  static SevenZipConvertHandle convertSevenZip({
    required String sourcePath,
    required String outputPath,
    void Function(int done, int total)? onProgress,
  }) {
    final receive = ReceivePort();
    final errorPort = ReceivePort();
    final exitPort = ReceivePort();
    final completer = Completer<int>();
    SendPort? controlPort;
    var cancelRequested = false;
    var finished = false;

    void finish() {
      if (finished) return;
      finished = true;
      receive.close();
      errorPort.close();
      exitPort.close();
    }

    void fail(String message, {String? detail, String? stack}) {
      if (!completer.isCompleted) {
        final remote = (stack == null || stack.trim().isEmpty)
            ? null
            : StackTrace.fromString(stack);
        completer.completeError(
          TaskFailureException(
            message,
            detail: detail,
            remoteStackTrace: stack,
          ),
          remote,
        );
      }
      finish();
    }

    receive.listen((message) {
      if (message is! Map) return;
      switch (message['type']) {
        case 'control':
          controlPort = message['port'] as SendPort;
          if (cancelRequested) controlPort!.send('cancel');
        case 'progress':
          onProgress?.call(message['done'] as int, message['total'] as int);
        case 'done':
          if (!completer.isCompleted) {
            completer.complete(message['size'] as int);
          }
          finish();
        case 'cancelled':
          if (!completer.isCompleted) {
            completer.completeError(const TaskCancelledException());
          }
          finish();
        case 'error':
          if (!completer.isCompleted) {
            final stack = message['stack'] as String?;
            completer.completeError(
              TaskFailureException(
                message['message'] as String? ?? '解压 7z 失败',
                detail: message['detail'] as String?,
                remoteStackTrace: stack,
              ),
              (stack == null || stack.trim().isEmpty)
                  ? null
                  : StackTrace.fromString(stack),
            );
          }
          finish();
      }
    });

    // 后台 Isolate 内部未捕获的异常（isolate 的 onError 通道）。
    errorPort.listen((message) {
      if (finished) return;
      var detail = '未知错误';
      String? stack;
      if (message is List && message.isNotEmpty) {
        detail = '${message.first}';
        if (message.length > 1 && message[1] != null) stack = '${message[1]}';
      } else if (message != null) {
        detail = '$message';
      }
      fail('7z 转换出现异常：$detail', detail: detail, stack: stack);
    });

    // 后台 Isolate 退出但没有发回结果（例如被系统因内存不足杀掉）：
    // 不能让界面永远卡在转换中，必须给出明确失败。
    exitPort.listen((_) {
      if (finished) return;
      // 先等一小会儿，确保已发出的 done / error 消息有机会先到。
      Future<void>.delayed(const Duration(milliseconds: 300), () {
        if (!finished) {
          fail('7z 转换意外退出（可能是内存不足），请重试或分批处理');
        }
      });
    });

    unawaited(
      Isolate.spawn(
        _sevenZipWorkerMain,
        <Object?>[receive.sendPort, sourcePath, outputPath],
        debugName: 'zip_squeezer_7z',
        onError: errorPort.sendPort,
        onExit: exitPort.sendPort,
      ).then<void>(
        (_) {},
        onError: (Object error, StackTrace stack) {
          if (!finished) {
            fail(
              '无法启动 7z 转换，请重试',
              detail: '$error',
              stack: '$stack',
            );
          }
        },
      ),
    );

    return SevenZipConvertHandle._(
      completer.future,
      () {
        cancelRequested = true;
        controlPort?.send('cancel');
      },
    );
  }

  /// 在后台 Isolate 中做“压缩前预览”：抽样几张图按当前设置真实试压一遍。
  static Future<PreviewReport> previewCompression(PreviewRequest request) {
    return Isolate.run(() => sampleCompressionPreview(request));
  }

  /// 在后台 Isolate 中读取压缩包内某个条目的原始字节（压缩后预览用）。
  static Future<Uint8ListPair> readEntries(
    String archivePath,
    String entryName, {
    String? compressedArchivePath,
    String? compressedEntryName,
  }) {
    return Isolate.run(
      () => Uint8ListPair(
        readArchiveEntry(archivePath, entryName),
        compressedArchivePath == null
            ? null
            : readArchiveEntry(compressedArchivePath, compressedEntryName ?? entryName),
      ),
    );
  }
}

/// 一对字节数据（原图 / 压缩后），用于在 Isolate 间传递。
class Uint8ListPair {
  const Uint8ListPair(this.original, this.compressed);

  final Uint8List? original;
  final Uint8List? compressed;
}

Future<void> _workerMain(List<Object?> args) async {
  final reply = args[0] as SendPort;
  final job = args[1] as ArchiveJob;
  final control = ReceivePort();
  reply.send(<String, Object?>{'type': 'control', 'port': control.sendPort});

  final cancel = CancelFlag();
  control.listen((message) {
    if (message == 'cancel') cancel.cancelled = true;
  });

  try {
    final result = await processArchive(
      job,
      onProgress: (progress) => reply.send(<String, Object?>{
        'type': 'progress',
        'data': progress,
      }),
      cancel: cancel,
    );
    reply.send(<String, Object?>{'type': 'done', 'data': result});
  } on TaskCancelledException {
    reply.send(<String, Object?>{'type': 'cancelled'});
  } on ArchiveFormatException catch (e, st) {
    reply.send(<String, Object?>{
      'type': 'error',
      'message': e.message,
      'detail': '${e.runtimeType}: $e',
      'stack': '$st',
    });
  } on OutputReplaceException catch (e, st) {
    reply.send(<String, Object?>{
      'type': 'error',
      'message': e.message,
      'detail': '${e.runtimeType}: $e'
          '${e.backupPath == null ? '' : ' | backupPath=${e.backupPath}'}'
          '${e.cause == null ? '' : ' | cause=${e.cause.runtimeType}: ${e.cause}'}',
      'stack': '$st',
    });
  } catch (e, st) {
    reply.send(<String, Object?>{
      'type': 'error',
      'message': friendlyFileError(e, fallback: '压缩失败，请确认存储空间充足且输出文件未被占用'),
      'detail': '${e.runtimeType}: $e',
      'stack': '$st',
    });
  } finally {
    control.close();
    Isolate.exit();
  }
}
Future<void> _sevenZipWorkerMain(List<Object?> args) async {
  final reply = args[0] as SendPort;
  final sourcePath = args[1] as String;
  final outputPath = args[2] as String;
  final control = ReceivePort();
  reply.send(<String, Object?>{'type': 'control', 'port': control.sendPort});

  final cancel = CancelFlag();
  control.listen((message) {
    if (message == 'cancel') cancel.cancelled = true;
  });

  try {
    final size = await sevenz.convertSevenZipToZip(
      sourcePath: sourcePath,
      outputPath: outputPath,
      onProgress: (done, total) => reply.send(<String, Object?>{
        'type': 'progress',
        'done': done,
        'total': total,
      }),
      isCancelled: () => cancel.cancelled,
    );
    reply.send(<String, Object?>{'type': 'done', 'size': size});
  } on sevenz.SevenZipCancelledException {
    reply.send(<String, Object?>{'type': 'cancelled'});
  } on ArchiveFormatException catch (e, st) {
    reply.send(<String, Object?>{
      'type': 'error',
      'message': e.message,
      'detail': '${e.runtimeType}: $e',
      'stack': '$st',
    });
  } catch (e, st) {
    reply.send(<String, Object?>{
      'type': 'error',
      'message': friendlyFileError(e, fallback: '解压 7z 失败，文件可能已损坏或存储空间不足'),
      'detail': '${e.runtimeType}: $e',
      'stack': '$st',
    });
  } finally {
    control.close();
    Isolate.exit();
  }
}
