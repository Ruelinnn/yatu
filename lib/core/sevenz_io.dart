/// 7z / cb7 漫画包支持（纯 Dart，不依赖系统 7z 程序）。
///
/// 做法：用 koni_sevenz 把 7z 解出来，顺序写成一个临时 zip（不压缩存储），
/// 之后复用既有的 zip 压缩流程（逐张读图 → 压缩 → 写 zip 结果），
/// 内存控制、预览与整包预算逻辑无需重写，同时实现 7z → zip/cbz 的转换。
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:koni_archive_core/io.dart' as kcore;
import 'package:koni_sevenz/koni_sevenz.dart' as k7z;

import 'content_detector.dart';
import 'formats.dart';
import 'models.dart';
import 'zip_io.dart'
    show
        ArchiveFormatException,
        ZipEntryInfo,
        ZipWriter,
        checkZipWriteLimits,
        kMaxImageEntryBytes,
        kMaxOtherEntryBytes,
        sanitizeEntryName;

/// 7z 文件头的魔数：'7' 'z' 0xBC 0xAF 0x27 0x1C。
const List<int> _k7zMagic = [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C];

/// 7z 转 zip 被用户取消。
class SevenZipCancelledException implements Exception {
  const SevenZipCancelledException();
}

bool _isSevenZipExtension(String path) {
  final ext = extensionOf(path);
  return ext == '.7z' || ext == '.cb7';
}

/// 是否是 7z / cb7：先看扩展名，再看文件头（兼容扩展名被改掉的 7z 压缩包）。
bool isSevenZipPath(String path) {
  if (_isSevenZipExtension(path)) return true;
  try {
    final f = File(path).openSync();
    try {
      final head = f.readSync(6);
      if (head.length < 6) return false;
      for (var i = 0; i < 6; i++) {
        if (head[i] != _k7zMagic[i]) return false;
      }
      return true;
    } finally {
      f.closeSync();
    }
  } catch (_) {
    return false;
  }
}

/// 把 7z 库抛出的异常转换为用户可理解的中文提示。
ArchiveFormatException _friendly(Object e) {
  if (e is ArchiveFormatException) return e;
  if (e is kcore.EncryptedArchiveException) {
    return ArchiveFormatException('这个 7z 有密码保护，暂不支持带密码的压缩包');
  }
  if (e is kcore.UnsupportedCompressionException) {
    return ArchiveFormatException(
        '这个 7z 用了暂不支持的压缩方式（如 PPMd / BCJ2 / bzip2），可以在电脑上用 7-Zip 另存为 zip 再试');
  }
  if (e is kcore.UnsupportedFeatureException) {
    return ArchiveFormatException('暂不支持这种 7z（分卷压缩或多文件头存储）');
  }
  if (e is kcore.CorruptArchiveException) {
    return ArchiveFormatException('7z 文件已损坏，或不是完整的 7z 压缩包');
  }
  if (e is kcore.ArchiveException) {
    return ArchiveFormatException('读取 7z 失败：${e.message}');
  }
  return ArchiveFormatException('读取 7z 失败：$e');
}

/// 只读 7z 文件头，快速统计图片张数（不解压图片，很快）。
Future<ArchiveSummary> scanSevenZip(String path) async {
  kcore.FileByteSource? src;
  k7z.SevenZReader? reader;
  try {
    src = await kcore.FileByteSource.open(path);
    reader = await k7z.SevenZReader.parse(
      const k7z.SevenZFormat(),
      src,
      const kcore.ArchiveReadOptions(),
    );
    var imageCount = 0;
    var imageBytes = 0;
    var otherCount = 0;
    var otherBytes = 0;
    final entryNames = <String>[];
    for (final e in reader.entries) {
      if (e.type != kcore.ArchiveEntryType.file) continue;
      entryNames.add(e.path);
      if (isCompressibleImageName(e.path)) {
        imageCount++;
        imageBytes += e.uncompressedSize;
      } else {
        otherCount++;
        otherBytes += e.uncompressedSize;
      }
    }
    // 7z 不额外解压抽样图片，只用文件名/目录结构/单页体积做识别；
    // 线索不足时保持未知，由界面沿用用户当前预设。
    final detection = ContentDetector.detect(
      archiveName: baseNameOf(path),
      entryNames: entryNames,
      imageCount: imageCount,
      totalImageBytes: imageBytes,
    );
    return ArchiveSummary(
      imageCount: imageCount,
      totalImageBytes: imageBytes,
      otherFileCount: otherCount,
      otherBytes: otherBytes,
      fileSize: src.length,
      detectedContent: detection.kind,
      detectionReason: detection.reason,
    );
  } catch (e) {
    throw _friendly(e);
  } finally {
    try {
      await reader?.close();
    } catch (_) {}
    try {
      await src?.close();
    } catch (_) {}
  }
}

/// 把 7z / cb7 解成一个临时 zip（条目原样“存储”，不二次压缩），返回写出的字节数。
///
/// [onProgress] 会收到 (已处理条目数, 总条目数)。
Future<int> convertSevenZipToZip({
  required String sourcePath,
  required String outputPath,
  void Function(int done, int total)? onProgress,
  bool Function()? isCancelled,
}) async {
  kcore.FileByteSource? src;
  k7z.SevenZReader? reader;
  ZipWriter? writer;
  try {
    src = await kcore.FileByteSource.open(sourcePath);
    reader = await k7z.SevenZReader.parse(
      const k7z.SevenZFormat(),
      src,
      const kcore.ArchiveReadOptions(),
    );
    final files = <kcore.ArchiveEntry>[];
    for (final e in reader.entries) {
      if (e.type == kcore.ArchiveEntryType.file) files.add(e);
    }
    if (files.isEmpty) {
      throw ArchiveFormatException('压缩包里没有可压缩的图片（支持 jpg / png / webp / bmp / tiff）');
    }

    // 输出是标准 ZIP：4 GB / 65534 个条目的硬限制提前检查。
    checkZipWriteLimits(entryCount: reader.entries.length, sourceSize: src.length);

    writer = ZipWriter.create(outputPath);
    // 目录条目原样保留（确保以 / 结尾）。
    for (final e in reader.entries) {
      if (e.type != kcore.ArchiveEntryType.directory) continue;
      final dirName = nameOf(e.path);
      if (dirName.isEmpty) continue;
      writer.addDirectory(ZipEntryInfo(
        name: dirName,
        rawName: Uint8List.fromList(utf8.encode(dirName)),
        flags: 0x0800,
        method: 0,
        crc32: 0,
        compressedSize: 0,
        uncompressedSize: 0,
        localHeaderOffset: 0,
        isUtf8: true,
      ));
    }

    var done = 0;
    for (final e in files) {
      if (isCancelled?.call() ?? false) {
        throw const SevenZipCancelledException();
      }
      final name = nameOf(e.path);
      onProgress?.call(done, files.length);
      if (name.isEmpty) {
        done++;
        continue;
      }
      final builder = BytesBuilder(copy: false);
      final limit = isCompressibleImageName(name)
          ? kMaxImageEntryBytes
          : kMaxOtherEntryBytes;
      var total = 0;
      await for (final chunk in reader.openRead(e)) {
        total += chunk.length;
        if (total > limit) {
          throw ArchiveFormatException(
            '解压后体积过大（上限 ${limit ~/ (1024 * 1024)} MB）：$name',
          );
        }
        builder.add(chunk);
      }
      final data = builder.takeBytes();
      writer.addStored(name, data);
      done++;
      onProgress?.call(done, files.length);
    }
    if (isCancelled?.call() ?? false) {
      throw const SevenZipCancelledException();
    }
    final size = writer.finish();
    writer = null;
    return size;
  } on SevenZipCancelledException {
    try {
      writer?.abort();
    } catch (_) {}
    rethrow;
  } catch (e) {
    try {
      writer?.abort();
    } catch (_) {}
    throw _friendly(e);
  } finally {
    try {
      await reader?.close();
    } catch (_) {}
    try {
      await src?.close();
    } catch (_) {}
  }
}

/// 统一条目名：去掉开头的 `/`、Windows 盘符，把 `\` 换成 `/`，
/// 消化掉 `..`（不允许向上越级）。清理后为空返回空串。
String nameOf(String raw) {
  final safe = sanitizeEntryName(raw);
  if (safe == null) return '';
  return safe.endsWith('/') ? safe.substring(0, safe.length - 1) : safe;
}
