/// 压缩包内容自动识别：区分「照片集」与「漫画」。
library;

import 'models.dart';

/// 一次识别结果。
class ContentDetection {
  const ContentDetection(this.kind, this.reason);

  final ArchiveContentKind kind;

  /// 简短中文原因，用于界面提示与运行日志溯源。
  final String reason;
}

/// 基于文件名、目录结构和抽样图片尺寸的轻量识别器。
///
/// 只做「有把握时才改判」：返回 [ArchiveContentKind.unknown] 时调用方应保留
/// 用户当前选择的内容预设，避免把明确选择的照片模式误改成漫画模式。
class ContentDetector {
  const ContentDetector._();

  /// 文件名里的漫画标记（汉化组、作者本、话数/卷数等）。
  static final RegExp _comicName = RegExp(
    r'汉化|漢化|禁漫|同人|漫画|コミック|COMIC|第\s*\d+\s*[话話章回卷]|ch\.?\s*\d+|vol\.?\s*\d+',
    caseSensitive: false,
  );

  /// 文件名里的图集标记（[21P1V]、[13P-79MB]、套图、写真、cos 等）。
  static final RegExp _photoName = RegExp(
    r'\[\s*\d+\s*[Pp]\s*\d*\s*[Vv]?\s*\]|\d+\s*[Pp]\s*\d*\s*[Vv]?\b|套图|写真|coser|cosplay|(^|[_\-\s])cos([_\-\s]|$)',
    caseSensitive: false,
  );

  /// 压缩包内部目录/文件结构里的漫画标记。
  static final RegExp _comicPath = RegExp(
    r'(^|/)original/|(^|/)第\s*\d+\s*[话話章回卷]/|/\d{4,5}_\d{6,}/|'
    r'(^|/)cover\.(jpe?g|png|webp|bmp)$|'
    r'(^|/)(元数据\.json|ComicInfo\.xml)$|'
    r'(^|/)(metadata|info)\.json$',
    caseSensitive: false,
  );

  /// 判断一个压缩包更像照片集还是漫画。
  ///
  /// [entryNames] 是压缩包内条目路径；[sampleDimensions] 是抽样图片的宽高
  /// （读不出时为 null），只在文件名和目录结构无法判断时参考。
  static ContentDetection detect({
    required String archiveName,
    List<String> entryNames = const <String>[],
    int imageCount = 0,
    int totalImageBytes = 0,
    List<(int, int)?>? sampleDimensions,
  }) {
    final lower = archiveName.toLowerCase();
    if (lower.endsWith('.cbz') || lower.endsWith('.cb7')) {
      return const ContentDetection(ArchiveContentKind.comic, 'CBZ 漫画格式');
    }
    for (final name in entryNames) {
      if (_comicPath.hasMatch(name)) {
        return const ContentDetection(ArchiveContentKind.comic, '漫画目录或元数据');
      }
    }
    if (_comicName.hasMatch(archiveName)) {
      return const ContentDetection(ArchiveContentKind.comic, '文件名含漫画标记');
    }
    if (_photoName.hasMatch(archiveName)) {
      return const ContentDetection(ArchiveContentKind.photo, '文件名含图集标记');
    }

    final valid = <(int, int)>[];
    if (sampleDimensions != null) {
      for (final d in sampleDimensions) {
        if (d == null) continue;
        final (w, h) = d;
        if (w > 0 && h > 0) valid.add((w, h));
      }
    }
    if (valid.isNotEmpty) {
      final landscape =
          valid.where((d) => d.$1 > d.$2 * 1.05).length;
      final portrait = valid.where((d) => d.$2 > d.$1 * 1.05).length;
      // 高分辨率宽图（如 2160 宽）基本是相机/图集照片，而不是按手机漫画规格压过的页图。
      if (valid.any((d) => d.$1 >= 1800 && d.$2 > d.$1)) {
        return const ContentDetection(ArchiveContentKind.photo, '图片分辨率较高');
      }
      // 同一包里横竖图混排，典型是套图/写真；漫画除封面外整本比例一致。
      if (landscape >= 1 &&
          portrait >= 1 &&
          landscape / valid.length >= 0.34) {
        return const ContentDetection(ArchiveContentKind.photo, '图片横竖混排');
      }
      if (landscape > portrait) {
        return const ContentDetection(ArchiveContentKind.photo, '横图居多');
      }
      if (portrait >= 1 && portrait / valid.length >= 0.6) {
        return const ContentDetection(ArchiveContentKind.comic, '竖版漫画页');
      }
    }

    if (archiveName.contains('#')) {
      return const ContentDetection(ArchiveContentKind.photo, '文件名带图集井号标签');
    }
    if (totalImageBytes > 0 && imageCount > 0) {
      final avgKb = totalImageBytes / imageCount / 1024;
      if (avgKb >= 1800) {
        return const ContentDetection(ArchiveContentKind.photo, '单页体积偏大');
      }
    }
    return const ContentDetection(ArchiveContentKind.unknown, '未命中识别规则');
  }
}