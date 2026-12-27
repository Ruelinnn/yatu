/// 压缩包处理流程：读 zip/cbz → 逐张压缩图片 → 重新打包。
///
/// 这里是同步重活，调用方需要放到后台 Isolate 里执行（见 services/task_runner.dart）。
/// 读写压缩包走 [ZipReader] / [ZipWriter]：同一时刻只在内存里保留当前这一张图片的数据，
/// 其余条目以分块流式方式搬运。
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'content_detector.dart';
import 'formats.dart';
import 'models.dart';
import 'target_compressor.dart';
import 'zip_io.dart';

export 'zip_io.dart' show ArchiveFormatException;

/// 取消标记：由 Isolate 里的控制消息置位。
class CancelFlag {
  bool cancelled = false;
}

class TaskCancelledException implements Exception {
  const TaskCancelledException();
}

/// 输出文件替换失败。
///
/// [backupPath] 非空表示原输出文件已被改名备份，但恢复失败；
/// 备份文件必须保留在磁盘上，交由用户手动恢复，任何清理逻辑都不得删除它。
class OutputReplaceException implements Exception {
  const OutputReplaceException(
    this.message, {
    this.backupPath,
    this.cause,
  });

  final String message;

  /// 恢复失败时保留的原文件备份完整路径；未产生备份或已恢复时为 null。
  final String? backupPath;

  /// 底层文件系统异常，便于排查。
  final Object? cause;

  @override
  String toString() => message;
}

/// 快速扫描压缩包内容（只读 zip 目录，不解压图片）。
ArchiveSummary scanArchive(String path) {
  final reader = ZipReader.open(path);
  try {
    var imageCount = 0;
    var imageBytes = 0;
    var otherCount = 0;
    var otherBytes = 0;
    final imageEntries = <ZipEntryInfo>[];
    final entryNames = <String>[];
    for (final entry in reader.entries) {
      if (!entry.isFile) continue;
      entryNames.add(entry.name);
      if (isCompressibleImageName(entry.name)) {
        imageEntries.add(entry);
        imageCount++;
        imageBytes += entry.uncompressedSize;
      } else {
        otherCount++;
        otherBytes += entry.uncompressedSize;
      }
    }
    var detection = ContentDetector.detect(
      archiveName: baseNameOf(path),
      entryNames: entryNames,
      imageCount: imageCount,
      totalImageBytes: imageBytes,
    );
    // 文件名和目录结构看不出来时，抽前 3 张图片的文件头看宽高：
    // 漫画多为统一竖页，图集多为高分辨率或横竖混排。只读文件头，不解码像素。
    if (detection.kind == ArchiveContentKind.unknown &&
        imageEntries.isNotEmpty) {
      final sampleDimensions = <(int, int)?>[];
      for (final entry in imageEntries.take(3)) {
        try {
          final bytes = reader.readEntry(
            entry,
            maxUncompressedBytes: kMaxImageEntryBytes,
          );
          sampleDimensions.add(TargetCompressor.readImageDimensions(bytes));
        } catch (_) {
          sampleDimensions.add(null);
        }
      }
      detection = ContentDetector.detect(
        archiveName: baseNameOf(path),
        entryNames: entryNames,
        imageCount: imageCount,
        totalImageBytes: imageBytes,
        sampleDimensions: sampleDimensions,
      );
    }
    return ArchiveSummary(
      imageCount: imageCount,
      totalImageBytes: imageBytes,
      otherFileCount: otherCount,
      otherBytes: otherBytes,
      fileSize: reader.fileSize,
      detectedContent: detection.kind,
      detectionReason: detection.reason,
    );
  } finally {
    reader.close();
  }
}

/// 安全条目名及其原始字节覆盖信息。
class _SafeEntryName {
  const _SafeEntryName(this.name, this.rawOverride, this.utf8Override);

  final String name;

  /// 只有原路径不安全、被清理时才需要覆盖原始名字节。
  final Uint8List? rawOverride;
  final bool? utf8Override;

  bool get overridden => rawOverride != null;
}

_SafeEntryName _safeNameOf(ZipEntryInfo entry, int fallbackIndex) {
  final sanitized = sanitizeEntryName(entry.name);
  if (sanitized == null) {
    // 整个路径清理后为空（例如全是 `..`、控制字符）：图片给一个占位名，其它条目会被跳过。
    final fallback = entry.isDirectory
        ? null
        : (isCompressibleImageName(entry.name) ? 'image_$fallbackIndex' : 'file_$fallbackIndex');
    if (fallback == null) {
      return const _SafeEntryName('', null, null);
    }
    final enc = encodeEntryName(fallback, preferUtf8: true);
    return _SafeEntryName(fallback, enc.bytes, enc.utf8);
  }
  if (sanitized == entry.name) {
    return _SafeEntryName(entry.name, null, null);
  }
  final enc = encodeEntryName(sanitized, preferUtf8: entry.isUtf8);
  return _SafeEntryName(sanitized, enc.bytes, enc.utf8);
}

/// 处理一个压缩包，返回完整结果。
///
/// [onProgress] 会在关键节点被调用；[cancel] 置位后会在下一张图之前抛出
/// [TaskCancelledException]（不留下半成品文件）。
Future<ArchiveResult> processArchive(
  ArchiveJob job, {
  required void Function(TaskProgress progress) onProgress,
  required CancelFlag cancel,
  /// 仅供测试注入替换失败场景；为 null 时使用 [replaceOutputFile]。
  void Function(String partPath, String outputPath)? replaceOutput,
}) async {
  final stopwatch = Stopwatch()..start();
  final options = job.options;
  final sourceName = baseNameOf(job.sourcePath);

  onProgress(TaskProgress(
    stage: '读取压缩包',
    finished: 0,
    total: 0,
    currentName: sourceName,
    fraction: 0.02,
  ));
  await Future<void>.delayed(Duration.zero);
  if (cancel.cancelled) throw const TaskCancelledException();

  final ZipReader reader;
  try {
    reader = ZipReader.open(job.sourcePath);
  } on ArchiveFormatException {
    rethrow;
  } catch (e) {
    throw ArchiveFormatException('无法读取压缩包（可能已损坏，或不是 zip / cbz 格式）：$e');
  }

  ZipWriter? writer;
  ZipReader? prevReader;
  var createdOutput = false;
  // 每一轮先写到 .part 临时文件，全部成功后再原子替换为最终输出；
  // 多轮重算时交替使用两个临时文件，避免在新一轮截断上一轮仍在读取的文件（Windows 下会失败）。
  final workParts = ['${job.outputPath}.part', '${job.outputPath}.part2'];
  String workPathOf(int pass) => workParts[pass % 2];
  try {
    final originalSize = reader.fileSize;
    final auto = options.autoTarget || options.readerOptimize;
    final useTotalBudget = !auto && options.sizeMode == SizeMode.totalArchive;

    final imageIndexByEntry = <ZipEntryInfo, int>{};
    final safeNames = <ZipEntryInfo, _SafeEntryName>{};
    final imageEntries = <ZipEntryInfo>[];
    var otherBytes = 0;
    var otherFiles = 0;
    var nameSeq = 0;
    for (final entry in reader.entries) {
      safeNames[entry] = _safeNameOf(entry, ++nameSeq);
      if (entry.isFile && isCompressibleImageName(entry.name)) {
        imageIndexByEntry[entry] = imageEntries.length;
        imageEntries.add(entry);
      } else if (entry.isFile) {
        otherBytes += entry.uncompressedSize;
        otherFiles++;
      }
    }
    final imageCount = imageEntries.length;
    final keptFileCount = otherFiles;
    if (imageCount == 0) {
      throw ArchiveFormatException(
        '压缩包里没有可压缩的图片（支持 jpg / png / webp / bmp / tiff）',
      );
    }

    // 传统 ZIP 的硬限制（4 GB / 65534 个条目）在写入前预先检查，避免处理到最后才失败。
    checkZipWriteLimits(
      entryCount: reader.entries.length,
      sourceSize: originalSize,
      targetBytes: useTotalBudget ? options.targetBytes : null,
    );

    // 非图片附件在搬运前先做一次完整性核对：
    // - 损坏的附件原样搬运但如实计数（输出校验会把它标出来，删除原包会被拦下）；
    // - 压缩算法不支持校验的附件原样搬运，并明确计为「未校验」。
    var corruptOtherCount = 0;
    var unverifiedOtherCount = 0;
    for (final entry in reader.entries) {
      if (!entry.isFile || imageIndexByEntry.containsKey(entry)) continue;
      if (cancel.cancelled) throw const TaskCancelledException();
      final check = reader.inspectEntry(entry, maxUncompressedBytes: kMaxOtherEntryBytes);
      switch (check.status) {
        case EntryIntegrity.ok:
          break;
        case EntryIntegrity.unverified:
          unverifiedOtherCount++;
        case EntryIntegrity.failed:
          corruptOtherCount++;
      }
    }

    // “整包 ≤ 目标”模式：先扣掉非图片内容和 zip 结构开销，再把剩余预算平摊给每张图。
    var budgetPerImage = auto ? 0 : options.targetBytes;
    var maxPasses = 1;
    if (useTotalBudget) {
      final overhead = otherBytes + reader.entries.length * 96 + 512;
      final available = options.targetBytes - overhead;
      if (available < imageCount * 512) {
        throw ArchiveFormatException(
          '目标太小：包里的非图片内容就有 ${formatBytes(otherBytes)}，装不下 $imageCount 张图片',
        );
      }
      budgetPerImage = math.max(512, (available * 0.97 / imageCount).floor());
      maxPasses = 3; // 预算估算可能有偏差，最多重来两轮
    }

    onProgress(TaskProgress(
      stage: '压缩图片',
      finished: 0,
      total: imageCount,
      currentName: sourceName,
      fraction: 0.05,
    ));
    await Future<void>.delayed(Duration.zero);
    if (cancel.cancelled) throw const TaskCancelledException();

    List<ImageResult>? finalResults;
    var lastWorkPath = workParts[0];
    int finalOutputSize = 0;
    var prevResults = <ImageResult>[];
    // 非图片条目（目录、说明文件等）原样搬运时名字不变：先预占名字，避免图片转格式后撞名。
    final reservedNames = <String>{
      for (final e in reader.entries)
        if (imageIndexByEntry[e] == null && safeNames[e]?.name.isNotEmpty == true)
          safeNames[e]!.name.toLowerCase(),
    };

    for (var pass = 0; pass < maxPasses; pass++) {
      Map<String, ZipEntryInfo>? prevByName;
      final workPath = workPathOf(pass);
      lastWorkPath = workPath;
      if (pass > 0) {
        prevReader = ZipReader.open(workPathOf(pass - 1));
        prevByName = {
          for (final e in prevReader.entries)
            if (!e.isDirectory) e.name: e,
        };
      }
      final out = ZipWriter.create(workPath);
      writer = out;
      final results = <ImageResult>[];
      // 每轮重新统计名字：同一轮内保证输出文件名不重复（自动加 _2、_3）。
      final usedNames = <String>{...reservedNames};
      var imageSeq = 0;

      void copyOther(ZipEntryInfo entry) {
        final safe = safeNames[entry]!;
        if (entry.isDirectory) {
          if (safe.overridden && safe.name.isEmpty) return;
          out.addDirectory(
            entry,
            rawNameOverride: safe.rawOverride,
            utf8Override: safe.utf8Override,
          );
        } else {
          out.copyRawStreamed(
            reader,
            entry,
            rawNameOverride: safe.rawOverride,
            utf8Override: safe.utf8Override,
          );
        }
      }

      for (final entry in reader.entries) {
        if (cancel.cancelled) throw const TaskCancelledException();

        final idx = imageIndexByEntry[entry];
        if (idx == null) {
          // 目录、说明文件、GIF 等：原封不动分块搬过去（分块搬运，避免整条读入内存）。
          copyOther(entry);
          continue;
        }

        final safe = safeNames[entry]!;
        onProgress(TaskProgress(
          stage: '压缩图片',
          finished: imageSeq,
          total: imageCount,
          currentName: safe.name.isEmpty ? entry.name : safe.name,
          fraction: 0.06 + 0.88 * (imageSeq / imageCount),
        ));
        final seq = imageSeq++;
        await Future<void>.delayed(Duration.zero);
        if (cancel.cancelled) throw const TaskCancelledException();

        // 多轮重算时：上一轮已经压得足够小的图片直接整条搬过来，不再重复解码。
        if (prevReader != null &&
            prevByName != null &&
            seq < prevResults.length) {
          final prev = prevResults[seq];
          if (!prev.ok) {
            // 上一轮已失败的条目（原图损坏或解码失败）不再重试，原样保留。
            copyOther(entry);
            results.add(prev);
            usedNames.add(prev.outputName.toLowerCase());
            continue;
          }
          if (prev.compressedBytes <= budgetPerImage) {
            final pe = prevByName[prev.outputName];
            if (pe != null &&
                pe.isFile &&
                pe.uncompressedSize == prev.compressedBytes) {
              out.copyRawStreamed(prevReader, pe);
              results.add(prev);
              usedNames.add(prev.outputName.toLowerCase());
              continue;
            }
          }
        }

        // 只在内存里放「这一张」的原始字节，并按图片上限拦截解压大小。
        Uint8List original;
        try {
          original = reader.readEntry(entry, maxUncompressedBytes: kMaxImageEntryBytes);
        } on ArchiveFormatException catch (e, st) {
          // 这一张读不出来（数据损坏、超限、压缩方式不支持）：原样搬运并记下原因。
          copyOther(entry);
          results.add(ImageResult(
            name: entry.name,
            originalBytes: entry.compressedSize,
            compressedBytes: entry.compressedSize,
            outputFormat: extensionOf(entry.name).replaceFirst('.', ''),
            error: e.message,
            errorStack: '${e.runtimeType}: ${e.message}\n$st',
            corrupt: _looksCorrupt(e.message),
          ));
          usedNames.add(safe.name.toLowerCase());
          continue;
        }

        try {
          final compressed = TargetCompressor.compressToTarget(
            original,
            name: entry.name,
            options: options,
            targetBytesOverride: budgetPerImage,
            compressedBudget:
                entry.method == methodDeflate ? entry.compressedSize : null,
          );
          if (compressed.passthrough) {
            // 原图未重编码：直接按原压缩字节搬运，磁盘体积与源条目完全一致，
            // 既不重复 Deflate 也不会因重写存储方式而变大。
            copyOther(entry);
            results.add(ImageResult(
              name: entry.name,
              outputName: safe.name,
              originalBytes: entry.compressedSize,
              compressedBytes: entry.compressedSize,
              outputFormat: extensionOf(entry.name).replaceFirst('.', ''),
              width: compressed.width,
              height: compressed.height,
              originalWidth: compressed.sourceWidth,
              originalHeight: compressed.sourceHeight,
              skipped: true,
            ));
            usedNames.add(safe.name.toLowerCase());
            continue;
          }
          // 格式变了（如 PNG → JPEG）扩展名也跟着改，避免「png 文件名里装着 jpeg 数据」。
          final desiredName = replaceExtension(
            safe.name,
            compressed.format == 'jpeg' ? 'jpg' : compressed.format,
          );
          // 转格式后若与已有条目重名（如 001.png 与 001.jpg 都转为 jpg），自动改名为 001_2.jpg。
          final outputName = _claimUniqueName(desiredName, usedNames);
          final writtenBytes = out.addCompactLike(entry, outputName, compressed.bytes);
          results.add(ImageResult(
            name: entry.name,
            outputName: outputName,
            originalBytes: entry.compressedSize,
            compressedBytes: writtenBytes,
            outputFormat: compressed.format,
            width: compressed.width,
            height: compressed.height,
            originalWidth: compressed.sourceWidth,
            originalHeight: compressed.sourceHeight,
            quality: compressed.quality,
            skipped: false,
          ));
        } catch (e, st) {
          // 单张失败不影响整个包：保留原图，把原因记下来。
          copyOther(entry);
          results.add(ImageResult(
            name: entry.name,
            originalBytes: entry.compressedSize,
            compressedBytes: entry.compressedSize,
            outputFormat: extensionOf(entry.name).replaceFirst('.', ''),
            error: _describeImageError(e),
            errorStack: '${e.runtimeType}: $e\n$st',
          ));
          usedNames.add(safe.name.toLowerCase());
        }
        // original 出了作用域即可被回收，下一张重新读新的。
        original = Uint8List(0);
      }

      onProgress(TaskProgress(
        stage: '写入压缩包',
        finished: imageCount,
        total: imageCount,
        currentName: baseNameOf(job.outputPath),
        fraction: 0.95,
      ));
      await Future<void>.delayed(Duration.zero);
      if (cancel.cancelled) throw const TaskCancelledException();

      // 收尾前先关闭上一轮仍在读取的 reader，再写出中央目录。
      prevReader?.close();
      prevReader = null;
      final outputSize = out.finish();
      writer = null;

      final needShrink = useTotalBudget &&
          outputSize > options.targetBytes &&
          pass < maxPasses - 1;
      if (needShrink) {
        final ratio = options.targetBytes / outputSize;
        budgetPerImage =
            math.max(256, (budgetPerImage * ratio * 0.97).floor());
        prevResults = results;
        continue;
      }
      finalResults = results;
      finalOutputSize = outputSize;
      break;
    }

    // 最终一轮已写入临时文件：替换为正式输出。
    (replaceOutput ?? replaceOutputFile)(lastWorkPath, job.outputPath);
    createdOutput = true;
    // 清理多轮重算留下的其它临时分卷。
    for (final path in workParts) {
      try {
        final part = File(path);
        if (part.existsSync()) part.deleteSync();
      } catch (_) {}
    }

    onProgress(TaskProgress(
      stage: '完成',
      finished: imageCount,
      total: imageCount,
      currentName: baseNameOf(job.outputPath),
      fraction: 1.0,
    ));

    final reachedTarget =
        !useTotalBudget || finalOutputSize <= options.targetBytes;
    return ArchiveResult(
      sourcePath: job.sourcePath,
      outputPath: job.outputPath,
      originalSize: originalSize,
      outputSize: finalOutputSize,
      images: finalResults!,
      targetBytes: options.targetBytes,
      sizeMode: options.sizeMode,
      elapsedMs: stopwatch.elapsedMilliseconds,
      keptFileCount: keptFileCount,
      autoTarget: auto,
      reachedTarget: reachedTarget,
      keptCorruptCount: corruptOtherCount,
      keptUnverifiedCount: unverifiedOtherCount,
    );
  } catch (_) {
    // 取消或出错：清理半成品，不留下疑似成功的结果。
    try {
      prevReader?.close();
    } catch (_) {}
    prevReader = null;
    writer?.abort();
    writer = null;
    if (createdOutput) {
      try {
        final f = File(job.outputPath);
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
    // 只清理自己的临时分卷；.bak 是用户原文件的备份，恢复失败时必须保留，绝不能在这里删除。
    for (final path in workParts) {
      try {
        final part = File(path);
        if (part.existsSync()) part.deleteSync();
      } catch (_) {}
    }
    rethrow;
  } finally {
    try {
      prevReader?.close();
    } catch (_) {}
    reader.close();
  }
}

/// 输出文件名去重：已被占用就在扩展名前加 _2、_3…（不区分大小写，兼容 Windows）。
String _claimUniqueName(String desired, Set<String> used) {
  final lower = desired.toLowerCase();
  if (!used.contains(lower)) {
    used.add(lower);
    return desired;
  }
  final ext = extensionOf(desired); // 含点，如 .jpg；可能为空
  final dot = desired.lastIndexOf('.');
  final base = (dot > 0 && ext.isNotEmpty && dot >= desired.length - ext.length)
      ? desired.substring(0, dot)
      : desired;
  for (var n = 2; n < 100000; n++) {
    final candidate = '${base}_$n$ext';
    final cLower = candidate.toLowerCase();
    if (!used.contains(cLower)) {
      used.add(cLower);
      return candidate;
    }
  }
  throw ArchiveFormatException('文件名重复太多，无法为「$desired」生成不重复的名字');
}

/// 从压缩包里取出指定条目的原始字节（预览页按需调用，可放在 Isolate 里跑）。
Uint8List? readArchiveEntry(String archivePath, String entryName) {
  final ZipReader reader;
  try {
    reader = ZipReader.open(archivePath);
  } on ArchiveFormatException {
    return null;
  }
  try {
    for (final entry in reader.entries) {
      if (entry.name == entryName && entry.isFile) {
        try {
          return reader.readEntry(entry, maxUncompressedBytes: kMaxImageEntryBytes);
        } on ArchiveFormatException {
          return null;
        }
      }
    }
    return null;
  } finally {
    reader.close();
  }
}

bool _looksCorrupt(String message) {
  return message.contains('CRC32') ||
      message.contains('损坏') ||
      message.contains('不完整') ||
      message.contains('解压大小') ||
      message.contains('大小与声明');
}

/// 将临时文件替换为正式输出文件。
///
/// 直接 rename 覆盖目标：POSIX 下为原子替换，Windows 下由 Dart 以替换方式移动文件。
/// 若目标存在且直接替换失败（如 Windows 下被其他程序占用），退回“旧文件改名备份 → 换入 →
/// 删除备份”的流程：
/// - 换入成功：尽力删除备份，返回；
/// - 换入失败、备份恢复成功：抛出 [OutputReplaceException]（backupPath 为 null）；
/// - 换入失败、备份恢复也失败：保留 `.bak` 备份文件不删除，抛出的异常带上备份路径，
///   提示用户手动恢复，绝不静默丢失原文件。
///
/// [rename] 仅供测试注入失败场景；默认直接调用 `File.renameSync`。
void replaceOutputFile(
  String partPath,
  String outputPath, {
  void Function(String from, String to)? rename,
}) {
  final doRename = rename ?? (String from, String to) => File(from).renameSync(to);
  final target = File(outputPath);
  try {
    doRename(partPath, outputPath);
    return;
  } on FileSystemException catch (e) {
    if (!target.existsSync()) {
      throw OutputReplaceException(
        '无法写入输出文件：${friendlyFileError(e, fallback: '写入失败，请检查输出目录')}',
        cause: e,
      );
    }
  }

  // 不覆盖已有备份：若之前恢复失败留下的 .bak 还在，换用 .bak.1 / .bak.2…
  final backupPath = _uniqueBackupPath(outputPath);
  final backup = File(backupPath);
  try {
    doRename(outputPath, backupPath);
  } on FileSystemException catch (e) {
    throw OutputReplaceException(
      '无法替换输出文件：${friendlyFileError(e, fallback: '原文件无法备份，已保留未改动')}',
      cause: e,
    );
  }

  try {
    doRename(partPath, outputPath);
  } on FileSystemException catch (e) {
    var restored = false;
    try {
      if (!target.existsSync() && backup.existsSync()) {
        doRename(backupPath, outputPath);
        restored = true;
      }
    } catch (_) {
      restored = false;
    }
    if (restored) {
      throw OutputReplaceException(
        '无法替换输出文件：${friendlyFileError(e, fallback: '换入失败')}；原输出文件已恢复',
        cause: e,
      );
    }
    final reason = friendlyFileError(e, fallback: '换入失败');
    throw OutputReplaceException(
      '写入输出文件失败（$reason），且原输出文件恢复失败。原文件备份已保留在：$backupPath，'
      '请排除占用或权限问题后，手动把备份改回原文件名',
      backupPath: backupPath,
      cause: e,
    );
  }

  // 换入成功后才清理备份；清理失败只留下一个无害的备份文件，不影响输出结果。
  try {
    if (backup.existsSync()) backup.deleteSync();
  } catch (_) {}
}

/// 为 [outputPath] 选择一个尚不存在的备份名，避免覆盖上一次恢复失败留下的备份。
String _uniqueBackupPath(String outputPath) {
  final base = '$outputPath.bak';
  if (!File(base).existsSync()) return base;
  for (var i = 1; i < 10000; i++) {
    final candidate = '$base.$i';
    if (!File(candidate).existsSync()) return candidate;
  }
  return base;
}

String _describeImageError(Object e) {
  if (e is FormatException) return e.message.isEmpty ? '无法解码图片' : e.message;
  if (e is StateError) return e.message.isEmpty ? '无法压到目标大小' : e.message;
  return friendlyFileError(e, fallback: '图片压缩失败');
}