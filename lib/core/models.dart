/// 压缩任务的数据模型。
///
/// 这里的所有类都是不可变的普通对象，可以直接通过 Isolate 传递。
library;

/// 压缩目标的作用范围。
enum SizeMode {
  /// 每张图片都不超过目标大小。
  perImage,

  /// 整个输出压缩包不超过目标大小（图片按张数平分预算）。
  totalArchive,
}

/// 输出图片格式。
enum OutputFormat {
  /// 不透明图片转 JPEG，带透明像素的保留 PNG。
  auto,

  /// 一律转 JPEG（透明区域铺白底）。
  jpeg,

  /// 一律保留 PNG（无损，体积下降有限，只能靠缩小尺寸达标）。
  png,
}

/// 自动识别出的压缩包内容类型。
enum ArchiveContentKind {
  /// 更像照片集/图包。
  photo,

  /// 更像漫画/条漫/扫描件。
  comic,

  /// 线索不足，保留用户当前选择的内容预设。
  unknown,
}

/// 压缩内容预设：按常见图片类型调整默认清晰度与缩放策略。
enum ContentPreset {
  /// 通用：均衡体积与清晰度（长边 1600、质量 82、4:2:0）；
  /// 压缩包被识别为漫画时自动改用漫画浏览优化参数。
  general,

  /// 普通照片：保留更大尺寸与色彩过渡（长边 1920、质量 85，不做调色板减色）；
  /// 同一批里如果混有漫画，会按压缩包内容自动识别并改用漫画浏览优化参数。
  photo,

  /// 普通漫画：质量 85、统一基线 JPEG 4:2:0（手机硬件解码更顺滑）；长边一般 1600，
  /// 高清原页（原图长边 ≥ 2400）保留到 2560。
  comic,
}

/// 一次压缩任务的参数。
class CompressionOptions {
  const CompressionOptions({
    required this.targetBytes,
    this.sizeMode = SizeMode.perImage,
    this.format = OutputFormat.auto,
    this.preset = ContentPreset.general,
    this.keepExif = false,
    this.keepExifTime = true,
    this.keepExifCamera = true,
    this.keepExifGps = false,
    this.keepExifOther = false,
    this.keepExifYear,
    this.maxLongEdge,
    this.minQuality = 40,
    this.autoTarget = false,
    this.readerOptimize = false,
    this.comicBrowseOptimize = false,
  });

  /// 目标大小（字节）。
  /// - [SizeMode.perImage]：每张图不超过它；
  /// - [SizeMode.totalArchive]：整个压缩包不超过它。
  final int targetBytes;

  final SizeMode sizeMode;
  final OutputFormat format;

  /// 内容预设，决定自动模式的默认长边、JPEG 质量与缩放插值。
  final ContentPreset preset;

  /// 总开关：是否保留 EXIF。默认关闭；关闭时重新编码会清除 EXIF 与 ICC。
  ///
  /// 开启后只保留下面四项中明确勾选的内容，未勾选的标签一律丢弃；
  /// 方向标签会重置为 1，缩略图始终移除。
  final bool keepExif;

  /// 保留拍摄时间类标签（DateTime / DateTimeOriginal / DateTimeDigitized / 时区与亚秒）。
  final bool keepExifTime;

  /// 保留相机与拍摄参数（厂商/机型、曝光、光圈、ISO、焦距、镜头型号等）。
  final bool keepExifCamera;

  /// 是否保留 GPS 定位信息。默认关闭。
  final bool keepExifGps;

  /// 保留其他扩展信息（厂商私有 MakerNote、设备/镜头序列号、用户注释等）。默认关闭。
  final bool keepExifOther;

  /// 仅当拍摄年份等于该值时保留 EXIF；null 表示不按年份筛选。
  final int? keepExifYear;

  /// 输出图片长边上限；null 表示不限制。
  final int? maxLongEdge;

  /// JPEG 质量下限（10–90）。质量降到下限仍超标时改为缩小尺寸。
  final int minQuality;

  /// 自动模式：不按固定字节数压，而是按“手机看漫画的清晰度标准”
  /// （长边一般 1600、高清原页 2560、JPEG 质量 82）自动压到合适大小。此时忽略 [targetBytes]。
  final bool autoTarget;

  /// 阅读优化模式：以提升打开与翻页速度为目标，不追求更小体积。
  /// 统一为基线 JPEG（4:2:0）、长边 ≤ 1600、去除 EXIF 等元数据；已符合要求的 JPEG 原样复用。
  final bool readerOptimize;

  /// 漫画浏览优化（用于自动识别出的漫画或普通漫画预设）：
  /// 自动模式下统一基线 JPEG 4:2:0、质量 85；长边一般 ≤ 1600，高清原页（原图长边 ≥ 2400）
  /// ≤ 2560；原图已高压缩（如 WebP）时最低只降到质量 70，还压不小就原样保留，不拿画质换体积；
  /// 指定大小模式下即使原图小于目标，也会先把非基线 4:2:0（如 4:4:4/渐进式/带元数据）
  /// 的旧漫画页重编码为手机硬件解码友好的基线 4:2:0，避免原样直通导致翻页卡顿。
  final bool comicBrowseOptimize;

  CompressionOptions copyWith({
    int? targetBytes,
    SizeMode? sizeMode,
    OutputFormat? format,
    ContentPreset? preset,
    bool? keepExif,
    bool? keepExifTime,
    bool? keepExifCamera,
    bool? keepExifGps,
    bool? keepExifOther,
    int? keepExifYear,
    bool clearKeepExifYear = false,
    int? maxLongEdge,
    bool clearMaxLongEdge = false,
    int? minQuality,
    bool? autoTarget,
    bool? readerOptimize,
    bool? comicBrowseOptimize,
  }) {
    return CompressionOptions(
      targetBytes: targetBytes ?? this.targetBytes,
      sizeMode: sizeMode ?? this.sizeMode,
      format: format ?? this.format,
      preset: preset ?? this.preset,
      keepExif: keepExif ?? this.keepExif,
      keepExifTime: keepExifTime ?? this.keepExifTime,
      keepExifCamera: keepExifCamera ?? this.keepExifCamera,
      keepExifGps: keepExifGps ?? this.keepExifGps,
      keepExifOther: keepExifOther ?? this.keepExifOther,
      keepExifYear:
          clearKeepExifYear ? null : (keepExifYear ?? this.keepExifYear),
      maxLongEdge: clearMaxLongEdge ? null : (maxLongEdge ?? this.maxLongEdge),
      minQuality: minQuality ?? this.minQuality,
      autoTarget: autoTarget ?? this.autoTarget,
      readerOptimize: readerOptimize ?? this.readerOptimize,
      comicBrowseOptimize:
          comicBrowseOptimize ?? this.comicBrowseOptimize,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is CompressionOptions &&
      other.targetBytes == targetBytes &&
      other.sizeMode == sizeMode &&
      other.format == format &&
      other.preset == preset &&
      other.keepExif == keepExif &&
      other.keepExifTime == keepExifTime &&
      other.keepExifCamera == keepExifCamera &&
      other.keepExifGps == keepExifGps &&
      other.keepExifOther == keepExifOther &&
      other.keepExifYear == keepExifYear &&
      other.maxLongEdge == maxLongEdge &&
      other.minQuality == minQuality &&
      other.autoTarget == autoTarget &&
      other.readerOptimize == readerOptimize &&
      other.comicBrowseOptimize == comicBrowseOptimize;

  @override
  int get hashCode => Object.hash(
        targetBytes,
        sizeMode,
        format,
        preset,
        keepExif,
        keepExifTime,
        keepExifCamera,
        keepExifGps,
        keepExifOther,
        keepExifYear,
        maxLongEdge,
        minQuality,
        autoTarget,
        readerOptimize,
        comicBrowseOptimize,
      );
}

/// 一个待处理的压缩包。
class ArchiveJob {
  const ArchiveJob({
    required this.sourcePath,
    required this.outputPath,
    required this.options,
  });

  final String sourcePath;
  final String outputPath;
  final CompressionOptions options;
}

/// 压缩包内容的快速统计（不解码图片，只读 zip 目录）。
class ArchiveSummary {
  const ArchiveSummary({
    required this.imageCount,
    required this.totalImageBytes,
    required this.otherFileCount,
    required this.otherBytes,
    required this.fileSize,
    this.detectedContent = ArchiveContentKind.unknown,
    this.detectionReason = '',
  });

  /// 自动识别的内容类型（扫描时根据文件名、目录结构与抽样尺寸判断）。
  final ArchiveContentKind detectedContent;

  /// 自动识别的简要原因，用于界面提示与日志。
  final String detectionReason;

  /// 可压缩的图片张数（jpg/png/webp/bmp/tiff，不含 gif）。
  final int imageCount;

  /// 这些图片解压后的总字节数。
  final int totalImageBytes;

  final int otherFileCount;
  final int otherBytes;

  /// 压缩包文件本身的大小。
  final int fileSize;

  bool get hasImages => imageCount > 0;
}

/// 单张图片的压缩结果。
class ImageResult {
  const ImageResult({
    required this.name,
    required this.originalBytes,
    required this.compressedBytes,
    required this.outputFormat,
    String? outputName,
    this.width,
    this.height,
    this.originalWidth,
    this.originalHeight,
    this.quality,
    this.skipped = false,
    this.error,
    this.errorStack,
    this.corrupt = false,
  }) : outputName = outputName ?? name;

  /// 原压缩包内的相对路径。
  final String name;

  /// 输出压缩包内的相对路径（转格式时扩展名会跟着变，如 001.png → 001.jpg）。
  final String outputName;

  /// 源条目在原压缩包内实际占用的字节数（compressedSize）。
  final int originalBytes;
  /// 结果条目在输出压缩包内实际占用的字节数（Deflate 时为压缩后的体积）。
  final int compressedBytes;

  /// 'jpeg' / 'png' / 原扩展名（原样保留时）。
  final String outputFormat;

  /// 输出尺寸。
  final int? width;
  final int? height;

  /// 原图尺寸（已按 EXIF 方向校正）。
  final int? originalWidth;
  final int? originalHeight;

  /// 最终 JPEG 质量；未重新编码时为 null。
  final int? quality;

  /// 原图已达标，未重新编码。
  final bool skipped;

  /// 压缩失败的原因；成功时为 null。失败时该图原样保留在压缩包里。
  final String? error;

  /// 失败时的原始异常类型、消息与堆栈文本（供运行日志溯源）；成功时为 null。
  final String? errorStack;

  /// 原图数据本身损坏（CRC 校验失败），区别于编码或尺寸不达标导致的压缩失败。
  final bool corrupt;

  bool get ok => error == null;
  int get savedBytes => originalBytes - compressedBytes;
  double get savedRatio =>
      originalBytes <= 0 ? 0 : (originalBytes - compressedBytes) / originalBytes;
}

/// 单个压缩包的压缩结果。
class ArchiveResult {
  const ArchiveResult({
    required this.sourcePath,
    required this.outputPath,
    required this.originalSize,
    required this.outputSize,
    required this.images,
    required this.targetBytes,
    required this.sizeMode,
    required this.elapsedMs,
    required this.keptFileCount,
    this.autoTarget = false,
    this.reachedTarget = true,
    this.keptCorruptCount = 0,
    this.keptUnverifiedCount = 0,
    this.savedTo,
    String? readPath,
  }) : readPath = readPath ?? sourcePath;

  final String sourcePath;
  final String outputPath;

  /// 实际用来读原图的 zip 路径。
  /// 一般就是 [sourcePath]；输入是 7z 时，[sourcePath] 是原 7z 文件（用于删除原包），
  /// 这里则是解出来的临时 zip（用于预览）。
  final String readPath;

  /// 输入压缩包大小。
  final int originalSize;

  /// 输出压缩包大小。
  final int outputSize;

  final List<ImageResult> images;
  final int targetBytes;
  final SizeMode sizeMode;
  final int elapsedMs;

  /// 原样保留的非图片文件数量（说明、目录、gif 等）。
  final int keptFileCount;

  /// 是否使用了“自动目标”模式。
  final bool autoTarget;

  /// 整包目标是否真的达成（输出大小 ≤ 目标）。每张图片模式恒为 true。
  final bool reachedTarget;

  /// 原样搬运的非图片附件中，校验发现已损坏的数量。
  final int keptCorruptCount;

  /// 原样搬运的非图片附件中，因压缩方式不支持而无法校验完整性的数量。
  final int keptUnverifiedCount;

  /// 另存到公共目录后的展示位置（如“下载/压图/xxx.cbz”）；未另存时为 null。
  final String? savedTo;

  ArchiveResult copyWithSavedTo(String? savedTo) => copyWith(savedTo: savedTo);

  ArchiveResult copyWith({
    String? sourcePath,
    String? savedTo,
    String? readPath,
    int? originalSize,
  }) =>
      ArchiveResult(
        sourcePath: sourcePath ?? this.sourcePath,
        outputPath: outputPath,
        originalSize: originalSize ?? this.originalSize,
        outputSize: outputSize,
        images: images,
        targetBytes: targetBytes,
        sizeMode: sizeMode,
        elapsedMs: elapsedMs,
        keptFileCount: keptFileCount,
        autoTarget: autoTarget,
        reachedTarget: reachedTarget,
        keptCorruptCount: keptCorruptCount,
        keptUnverifiedCount: keptUnverifiedCount,
        savedTo: savedTo ?? this.savedTo,
        readPath: readPath ?? this.readPath,
      );

  int get savedBytes => originalSize - outputSize;
  double get savedRatio =>
      originalSize <= 0 ? 0 : (originalSize - outputSize) / originalSize;

  int get compressedCount => images.where((i) => i.ok && !i.skipped).length;
  int get skippedCount => images.where((i) => i.skipped).length;
  int get failedCount => images.where((i) => !i.ok).length;

  /// 原图数据损坏（CRC 失败）的张数。
  int get corruptCount => images.where((i) => i.corrupt).length;
}

/// 处理过程中回报给 UI 的进度。
class TaskProgress {
  const TaskProgress({
    required this.stage,
    required this.finished,
    required this.total,
    required this.currentName,
    required this.fraction,
  });

  /// 当前阶段文案：读取压缩包 / 压缩图片 / 写入压缩包 / 完成。
  final String stage;

  /// 已处理的图片张数。
  final int finished;
  final int total;

  /// 当前正在处理的文件（压缩包名或图片名）。
  final String currentName;

  /// 当前压缩包内的总进度 0–1。
  final double fraction;
}