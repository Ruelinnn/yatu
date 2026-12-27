/// 压缩前预览：从压缩包里均匀抽出几张图片，按**当前设置**真实试压一遍，
/// 把原图和试压结果写到临时目录，供界面做“原图 / 压缩后 / 并排”对比。
///
/// 只对抽样图片处理（默认最多 8 张）；正式压缩时使用完全相同的参数和代码。
/// 同步重活，调用方需要放到后台 Isolate 里执行（见 services/task_runner.dart）。
library;

import 'dart:io';
import 'dart:math' as math;

import 'formats.dart';
import 'models.dart';
import 'target_compressor.dart';
import 'zip_io.dart';

/// 一次压缩前预览的请求（可跨 Isolate 传递）。
class PreviewRequest {
  const PreviewRequest({
    required this.sourcePath,
    required this.options,
    required this.tempDir,
    this.maxSamples = 8,
  });

  final String sourcePath;
  final CompressionOptions options;

  /// 用来放原图 / 试压结果临时文件的目录（由调用方提供）。
  final String tempDir;

  final int maxSamples;
}

/// 一张抽样图片的试压结果：只带临时文件路径和小字段。
class PreviewItem {
  const PreviewItem({
    required this.name,
    required this.originalPath,
    required this.compressedPath,
    required this.originalBytes,
    required this.compressedBytes,
    required this.originalWidth,
    required this.originalHeight,
    required this.width,
    required this.height,
    required this.format,
    this.quality,
    this.skipped = false,
  });

  final String name;
  final String originalPath;
  final String compressedPath;
  final int originalBytes;
  final int compressedBytes;
  final int originalWidth;
  final int originalHeight;
  final int width;
  final int height;

  /// 'jpeg' / 'png' 或原样保留时的原格式。
  final String format;
  final int? quality;

  /// 原图已达标，没有重新编码（前后完全一致）。
  final bool skipped;

  double get savedRatio =>
      originalBytes <= 0 ? 0 : (originalBytes - compressedBytes) / originalBytes;
}

/// 压缩前预览的报告。
class PreviewReport {
  const PreviewReport({
    required this.items,
    required this.imageCount,
    required this.archiveSize,
    required this.estimatedOutputBytes,
    required this.failedCount,
    required this.tempDir,
  });

  final List<PreviewItem> items;

  /// 压缩包里的图片总张数。
  final int imageCount;

  /// 原压缩包大小（字节）。
  final int archiveSize;

  /// 按抽样比例推算的“整包压缩后大约多大”（字节）。
  final int estimatedOutputBytes;

  /// 抽样里试压失败的张数（正式压缩时这些图会原样保留）。
  final int failedCount;

  final String tempDir;
}

/// 同步执行一次抽样试压，返回报告。
///
/// 压缩包打不开 / 没有图片时抛 [ArchiveFormatException]。
PreviewReport sampleCompressionPreview(PreviewRequest req) {
  final reader = ZipReader.open(req.sourcePath);
  try {
    final entries = reader.entries;
    final imageEntries = <ZipEntryInfo>[];
    var otherBytes = 0;
    for (final e in entries) {
      if (!e.isFile) continue;
      if (isCompressibleImageName(e.name)) {
        imageEntries.add(e);
      } else {
        otherBytes += e.uncompressedSize;
      }
    }
    final n = imageEntries.length;
    if (n == 0) {
      throw ArchiveFormatException(
        '压缩包里没有可压缩的图片（支持 jpg / png / webp / bmp / tiff）',
      );
    }

    // 和正式压缩一致的每张预算（整包模式要扣掉非图片内容和 zip 结构开销）。
    final options = req.options;
    final auto = options.autoTarget || options.readerOptimize;
    final useTotal =
        !auto && options.sizeMode == SizeMode.totalArchive;
    var budgetPerImage = options.targetBytes;
    if (useTotal) {
      final overhead = otherBytes + entries.length * 96 + 512;
      final available = options.targetBytes - overhead;
      budgetPerImage = math.max(512, (available * 0.97 / n).floor());
    }

    // 临时目录：先清掉上一次的预览文件。
    final dir = Directory(req.tempDir);
    if (dir.existsSync()) {
      for (final f in dir.listSync()) {
        try {
          f.deleteSync(recursive: true);
        } catch (_) {}
      }
    } else {
      dir.createSync(recursive: true);
    }

    // 均匀抽样：第一张、中间、最后一张都照顾到。
    final k = math.min(req.maxSamples, n);
    final indices = <int>{};
    if (k == 1) {
      indices.add(0);
    } else {
      for (var i = 0; i < k; i++) {
        indices.add((i * (n - 1) / (k - 1)).round());
      }
    }

    final items = <PreviewItem>[];
    var failed = 0;
    var sampleOrigBytes = 0;
    var sampleOutBytes = 0;
    var seq = 0;
    for (final index in indices.toList()..sort()) {
      final entry = imageEntries[index];
      try {
        final original = reader.readEntry(
          entry,
          maxUncompressedBytes: kMaxImageEntryBytes,
        );
        final compressed = TargetCompressor.compressToTarget(
          original,
          name: entry.name,
          options: options,
          targetBytesOverride: budgetPerImage,
          compressedBudget:
              entry.method == methodDeflate ? entry.compressedSize : null,
        );
        final origExt = extensionOf(entry.name);
        final outExt = compressed.passthrough
            ? origExt
            : (compressed.format == 'jpeg' ? '.jpg' : '.${compressed.format}');
        final origPath = '${dir.path}/p${seq}_orig$origExt';
        final outPath = '${dir.path}/p${seq}_new$outExt';
        File(origPath).writeAsBytesSync(original, flush: true);
        File(outPath).writeAsBytesSync(compressed.bytes, flush: true);
        items.add(PreviewItem(
          name: entry.name,
          originalPath: origPath,
          compressedPath: outPath,
          originalBytes: original.length,
          compressedBytes: compressed.bytes.length,
          originalWidth: compressed.sourceWidth,
          originalHeight: compressed.sourceHeight,
          width: compressed.width,
          height: compressed.height,
          format: compressed.format,
          quality: compressed.quality,
          skipped: compressed.passthrough,
        ));
        sampleOrigBytes += original.length;
        sampleOutBytes += compressed.bytes.length;
        seq++;
      } catch (_) {
        failed++;
      }
    }

    // 按抽样得到的压缩比推算整包大小（图片部分按比例，其它内容原样保留）。
    final totalImageBytes =
        imageEntries.fold<int>(0, (sum, e) => sum + e.uncompressedSize);
    final ratio = sampleOrigBytes <= 0 ? 1.0 : sampleOutBytes / sampleOrigBytes;
    var estimate = (totalImageBytes * ratio + otherBytes + entries.length * 96 + 512)
        .round();
    estimate = math.max(estimate, 1024);
    if (useTotal && estimate > options.targetBytes) {
      estimate = options.targetBytes;
    }

    return PreviewReport(
      items: items,
      imageCount: n,
      archiveSize: reader.fileSize,
      estimatedOutputBytes: estimate,
      failedCount: failed,
      tempDir: req.tempDir,
    );
  } finally {
    reader.close();
  }
}