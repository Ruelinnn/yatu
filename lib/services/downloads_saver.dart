/// 安卓系统文件相关的平台通道封装（全部在 MainActivity.kt 里实现）：
/// - [pickArchives]：用系统文件选择器选 zip/cbz，返回缓存副本路径 + 原始文档 URI；
/// - [DownloadsSaver.saveToDownloads]：把结果写回原压缩包所在文件夹，或公共“下载/压图”
///   （MediaStore 写入，不需要申请存储权限）；
/// - [deleteDocuments]：删除原压缩包（需要选择时拿到的可写授权）。
///
/// 非安卓平台全部返回空 / 0，调用方走普通文件路径逻辑。
library;

import 'dart:io';

import 'package:flutter/services.dart';

class PickedDoc {
  const PickedDoc({
    required this.path,
    required this.name,
    required this.size,
    required this.uri,
  });

  /// App 缓存里的副本路径（给流式 zip 读取器用）。
  final String path;
  final String name;
  final int size;

  /// 原始文件的系统文档 URI（content://...）。
  final String uri;
}

/// 安卓选择器的结果：选到的文件 + 需要告诉用户的提示（为什么没加进来）。
class PickOutcome {
  const PickOutcome({required this.files, this.message});

  final List<PickedDoc> files;

  /// 没加进来 / 部分没加进来时的原因；用户主动取消时为 null。
  final String? message;
}

class AndroidDocs {
  const AndroidDocs._();

  static const MethodChannel _channel =
      MethodChannel('com.yatu.zip_squeezer/storage');

  /// 打开系统文件选择器（可多选 zip / cbz）。
  static Future<PickOutcome> pickArchives() async {
    if (!Platform.isAndroid) return const PickOutcome(files: []);
    try {
      final raw = await _channel.invokeMethod<dynamic>('pickArchives');
      final out = <PickedDoc>[];
      String? message;
      if (raw is Map) {
        final list = raw['files'];
        final msg = raw['message'] as String?;
        if (msg != null && msg.trim().isNotEmpty) message = msg.trim();
        if (list is List) {
          for (final item in list) {
            final doc = _parse(item);
            if (doc != null) out.add(doc);
          }
        }
      } else if (raw is List) {
        // 兼容旧版返回格式。
        for (final item in raw) {
          final doc = _parse(item);
          if (doc != null) out.add(doc);
        }
      }
      return PickOutcome(files: out, message: message);
    } on PlatformException catch (e) {
      return PickOutcome(
        files: const [],
        message: '打开文件选择器失败：${e.message ?? e.code}',
      );
    } catch (e) {
      return PickOutcome(
        files: const [],
        message: '打开文件选择器失败：$e',
      );
    }
  }

  static PickedDoc? _parse(dynamic item) {
    if (item is! Map) return null;
    final path = item['path'] as String?;
    final name = item['name'] as String?;
    final uri = item['uri'] as String?;
    if (path == null || name == null || uri == null) return null;
    return PickedDoc(
      path: path,
      name: name,
      size: (item['size'] as num?)?.toInt() ?? 0,
      uri: uri,
    );
  }

  /// 删除原压缩包，返回成功删除的数量。
  static Future<int> deleteDocuments(List<String> uris) async {
    if (!Platform.isAndroid || uris.isEmpty) return 0;
    try {
      return await _channel
              .invokeMethod<int>('deleteDocuments', {'uris': uris}) ??
          0;
    } catch (_) {
      return 0;
    }
  }
}

class DownloadsSaver {
  const DownloadsSaver._();

  /// 把 [sourcePath] 另存到公共目录。
  /// 传了 [originalDocUri] 时会先尝试写回原压缩包所在的“下载”子文件夹，
  /// 不行再存到“下载/压图”。成功返回展示路径（如“下载/漫画/x.cbz”）。
  static Future<String?> saveToDownloads(
    String sourcePath,
    String fileName, {
    String? originalDocUri,
  }) async {
    if (!Platform.isAndroid) return null;
    try {
      final lower = fileName.toLowerCase();
      final mime = lower.endsWith('.cbz')
          ? 'application/vnd.comicbook+zip'
          : 'application/zip';
      return await AndroidDocs._channel.invokeMethod<String>('saveToFolder', {
        'sourcePath': sourcePath,
        'fileName': fileName,
        'mimeType': mime,
        'originalDocUri': originalDocUri,
      });
    } catch (_) {
      return null;
    }
  }
}