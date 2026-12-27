/// 单张图片的压缩核心（纯 Dart，可跑在后台 Isolate）。
///
/// 两种工作方式：
/// 1. **自动模式**（[CompressionOptions.autoTarget]）：按固定清晰度标准编码一次，
///    长边不超过 [kAutoLongEdge]、JPEG 质量 [kAutoQuality]。
/// 2. **指定大小模式**：把每张图压到不超过目标字节数。JPEG 使用插值搜索寻找
///    不超过目标的最大质量，质量降到下限仍超标时再按面积比例缩小尺寸重新编码。
///
/// 解码失败抛 [FormatException]；极端情况无法达标抛 [StateError]。
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'formats.dart';
import 'models.dart';
import 'zip_io.dart' show deflateZipRaw;

/// 自动模式默认的长边上限（手机屏幕横竖最长边一般 2400～2800，1600 看漫画足够清晰）。
const int kAutoLongEdge = 1600;

/// 自动模式使用的 JPEG 质量。
const int kAutoQuality = 82;

/// 照片预设的自动模式参数：保留更大尺寸，质量略高。
const int kPhotoAutoLongEdge = 1920;
const int kPhotoAutoQuality = 85;

/// 漫画浏览优化：长边上限与质量。
const int kComicAutoLongEdge = 1600;
const int kComicAutoQuality = 85;

/// 高分辨率漫画原页（原图长边 ≥ [kComicHiResMinSource] 像素，如 2000～3000 px 的
/// 高清扫描 / PNG 原档）改用 [kComicHiResLongEdge]：按 1600 缩会明显糊掉线条和网点，
/// 按 2560 仍能省 80% 以上且观感与原图基本一致。普通尺寸的页面继续按 1600 压。
const int kComicHiResMinSource = 2400;
const int kComicHiResLongEdge = 2560;

/// 漫画浏览优化「不越压越大」时允许降到的质量下限（70）。
/// q70 仍比原图大且允许原样保留时，直接保留原图，不再为省几个百分点把已高压缩的
/// 原图（如 WebP 漫画包）硬降到 q30。只有必须重编码（缩尺寸 / 清元数据）时才继续降。
const int kComicNoLargerMinQuality = 70;

/// 允许解码的最大像素数（约 6400 万像素，可覆盖 6750×9000 等常见高清图）。
/// 按每像素 3~4 字节估算，解码后的像素缓冲覆盖 72MP、100MP 相机原图；按每像素 3~4 字节估算像素缓冲约 384~512 MB；超过该上限时在解码前
/// 直接拒绝并给出提示，防止单张超大图片耗尽内存导致进程被系统终止。
const int kMaxSafePixels = 128 * 1024 * 1024;

/// 解码预算的估算方式：每像素按 RGBA 4 字节计算（实际解码结果可能是 3 通道或 16 位）。
const int kBytesPerPixelEstimate = 4;

/// 阅读优化模式默认的长边上限与 JPEG 质量。
/// 目标是“打开快、翻页顺”，不是把体积压到最小：画质比自动模式略高一点。
const int kReaderLongEdge = 1600;
const int kReaderQuality = 85;

/// 一次成功压缩的结果。
class CompressedImage {
  const CompressedImage({
    required this.bytes,
    required this.format,
    required this.width,
    required this.height,
    required this.sourceWidth,
    required this.sourceHeight,
    this.quality,
    this.passthrough = false,
  });

  final Uint8List bytes;

  /// 'jpeg' / 'png'，或原样保留时的原扩展名（不含点）。
  final String format;

  /// 输出尺寸。
  final int width;
  final int height;

  /// 原图尺寸（已校正 EXIF 方向）。
  final int sourceWidth;
  final int sourceHeight;

  /// 最终 JPEG 质量；PNG 或原样保留时为 null。
  final int? quality;

  /// 原图已达标、直接返回。
  final bool passthrough;
}

/// JPEG 文件头探测结果。
class _JpegProbe {
  const _JpegProbe(
    this.isJpeg,
    this.sofMarker,
    this.hasMetadata,
    this.sampling420, {
    this.lumaQuantAvg = 0,
  });

  final bool isJpeg;

  /// 0xC0 基线 / 0xC1 扩展顺序 / 0xC2 渐进 / 其它 SOF；0 表示没读到。
  final int sofMarker;

  /// 是否含有 EXIF、XMP、ICC、注释等需要清理的元数据。
  final bool hasMetadata;

  /// 是否为 4:2:0 色度采样（或灰度图）。
  final bool sampling420;

  /// 亮度量化表 64 个系数的平均值；越大说明压缩表越粗、原图已经被压得很小。
  /// 读不到量化表时为 0，此时不做“跳过重编码”的判断。
  final double lumaQuantAvg;

  /// 可以在阅读优化里原样复用：标准基线、4:2:0、无多余元数据。
  bool get reusable =>
      isJpeg && sofMarker == 0xC0 && !hasMetadata && sampling420;
}

/// JPEG 试压结果。
class _JpegAttempt {
  const _JpegAttempt(this.bytes, this.quality, this.floorSize);

  /// 不超过目标的编码结果；无法达标时为 null。
  final Uint8List? bytes;
  final int quality;

  /// 质量降到下限时的体积（用于估算该缩多少尺寸）。
  final int floorSize;
}

class TargetCompressor {
  const TargetCompressor._();

  /// 指定大小模式下，最多“缩尺寸重来”的轮数（PNG 无损时可能需要多轮）。
  static const int _maxPasses = 8;
  static const int _maxQuality = 95;

  /// 仅测试用：累计调用 JPEG 编码器的次数，用于验证没有重复编码。
  static int debugJpegEncodeCount = 0;

  /// 把 [input] 压缩到不超过 [targetBytes]（未指定时用 options.targetBytes）。
  ///
  /// [CompressionOptions.autoTarget] 为 true 时忽略目标字节数，按自动标准压缩。
  /// [paletteQuantizer] 仅在指定大小模式下 PNG 需要调色板减色时生效，默认 octree；
  /// 基准工具用它来对比 octree 与 neuralNet 的体积/画质。
  static CompressedImage compressToTarget(
    Uint8List input, {
    required String name,
    required CompressionOptions options,
    int? targetBytesOverride,
    int? compressedBudget,
    img.QuantizeMethod paletteQuantizer = img.QuantizeMethod.octree,
  }) {
    final auto = options.autoTarget;
    final comicBrowse = options.comicBrowseOptimize && !options.readerOptimize;
    final target = targetBytesOverride ?? options.targetBytes;
    // 将解码器的全局像素上限收紧到同一水平，作为文件头无法识别时的兜底保护。
    if (img.Decoder.defaultMaxPixels > kMaxSafePixels ||
        img.Decoder.defaultMaxPixels <= 0) {
      img.Decoder.defaultMaxPixels = kMaxSafePixels;
    }
    // 先只读文件头获取尺寸，超限时在解码前抛出异常，避免进入解码阶段。
    final headerDims = readImageDimensions(input);
    _checkPixelBudget(headerDims);
    final isJpegInput =
        kJpegExtensions.contains(extensionOf(name)) ||
        (input.length >= 2 && input[0] == 0xFF && input[1] == 0xD8);
    final jpegProbe = isJpegInput ? _probeJpeg(input) : null;

    // 阅读优化：仅凭文件头即可确认「基线 + 4:2:0 + 无 EXIF/ICC 等元数据 + 尺寸不超标」时
    // 直接原样复用，无需解码，内存占用最低。
    final jpegPassthroughFormat = _passthroughFormat(name, input);
    final headerLong = headerDims == null
        ? null
        : math.max(headerDims.$1, headerDims.$2);

    if (options.readerOptimize) {
      final readerCap = options.maxLongEdge ?? kReaderLongEdge;
      if (headerDims != null &&
          jpegProbe != null &&
          jpegProbe.reusable &&
          math.max(headerDims.$1, headerDims.$2) <= readerCap) {
        return CompressedImage(
          bytes: input,
          format: jpegPassthroughFormat,
          width: headerDims.$1,
          height: headerDims.$2,
          sourceWidth: headerDims.$1,
          sourceHeight: headerDims.$2,
          passthrough: true,
        );
      }
    }

    // 已经压得很狠的标准 JPEG（基线、4:2:0、无元数据、亮度量化表很粗）：
    // 自动模式此前会解码并重新编码两次后再退回原图，纯属浪费时间和内存。
    // 这里只凭文件头直接原样复用；含元数据、非 4:2:0、需要缩尺寸或强制 PNG 时仍走正常流程。
    if (auto &&
        jpegProbe != null &&
        jpegProbe.reusable &&
        jpegProbe.lumaQuantAvg >= _alreadyTightJpegLumaQuantAvg &&
        options.format != OutputFormat.png &&
        headerDims != null) {
      final autoCap = options.maxLongEdge ??
          (comicBrowse
              ? comicBrowseLongEdgeFor(headerLong!)
              : autoLongEdgeFor(options.preset));
      if (headerLong! <= autoCap) {
        return CompressedImage(
          bytes: input,
          format: jpegPassthroughFormat,
          width: headerDims.$1,
          height: headerDims.$2,
          sourceWidth: headerDims.$1,
          sourceHeight: headerDims.$2,
          passthrough: true,
        );
      }
    }

    img.Image? decoded;
    try {
      // image 包的 decodeImage 会先用 findDecoderForData/isValidFile 做格式嗅探；
      // 实测 60MP、带大段 EXIF 的标准 JPEG 会被误判无效而返回 null，但同一个
      // JpegDecoder 直接解码是正常的。JPEG 直接交给专用解码器，绕过这层嗅探。
      final isJpegMagic =
          input.length >= 2 && input[0] == 0xFF && input[1] == 0xD8;
      decoded = isJpegMagic
          ? img.JpegDecoder().decode(input)
          : img.decodeImage(input);
    } catch (_) {
      throw const FormatException('无法解码，可能不是受支持的图片格式');
    }
    if (decoded == null) {
      throw const FormatException('无法解码，可能不是受支持的图片格式');
    }
    // 先备份需要保留的 EXIF，再按方向旋正；写回前会把方向标签重置为 1。
    final preservedExif = _preserveExif(decoded.exif, options);
    // 按 EXIF 方向旋正，避免手机竖拍照片被压成横的。
    img.Image? oriented = img.bakeOrientation(decoded);
    // 解码结果在旋转之后就用不到了，尽早断开引用，降低峰值内存。
    decoded = null;
    final srcW = oriented.width;
    final srcH = oriented.height;
    final longEdge = math.max(srcW, srcH);

    final transparent = oriented.hasAlpha ? _hasTransparency(oriented) : false;
    final wantPng = switch (options.format) {
      OutputFormat.png => true,
      OutputFormat.jpeg => false,
      OutputFormat.auto => transparent,
    };

    // 实际生效的长边上限：自动模式按内容预设取默认值，可被高级选项覆盖；
    // 漫画浏览优化在指定大小模式下也限制到漫画长边，避免超大页图继续拖慢翻页。
    final preset = options.preset;
    final comicCap = comicBrowseLongEdgeFor(longEdge);
    final manualCap = comicBrowse
        ? (options.maxLongEdge == null
              ? comicCap
              : math.min(options.maxLongEdge!, comicCap))
        : options.maxLongEdge;
    final cap = auto
        ? (options.maxLongEdge ??
              (comicBrowse ? comicCap : autoLongEdgeFor(preset)))
        : manualCap;
    final needsResize = cap != null && longEdge > cap;

    // 阅读优化：不透明图统一编码为「基线 JPEG + 4:2:0 色度 + 去除元数据」，
    // 以兼容移动端硬件解码并减少解码耗时；带透明像素的 PNG 保留透明，仅清除元数据后重编码。
    // 可复用的标准 JPEG 已在上方提前返回，走到这里说明需要重新编码。
    if (options.readerOptimize) {
      final readerCap = options.maxLongEdge ?? kReaderLongEdge;
      final readerNeedsResize = longEdge > readerCap;
      img.Image work;
      if (transparent) {
        work = oriented;
        oriented = null;
      } else {
        // 不透明图统一成 3 通道：只有全透明通道但无透明像素的图也铺白底。
        final opaque = oriented.hasAlpha ? _flattenOnWhite(oriented) : oriented;
        oriented = null;
        work = (opaque.numChannels == 3 && opaque.format == img.Format.uint8)
            ? opaque
            : opaque.convert(format: img.Format.uint8, numChannels: 3);
      }
      var w = srcW;
      var h = srcH;
      img.Image finalImg = work;
      if (readerNeedsResize) {
        final scale = readerCap / longEdge;
        w = math.max(1, (srcW * scale).round());
        h = math.max(1, (srcH * scale).round());
        finalImg = _resize(work, w, h, preset);
      }
      if (transparent) {
        return CompressedImage(
          bytes: _encodePng(finalImg),
          format: 'png',
          width: w,
          height: h,
          sourceWidth: srcW,
          sourceHeight: srcH,
        );
      }
      return CompressedImage(
        bytes: _encodeJpeg(finalImg, kReaderQuality, exif: preservedExif),
        format: 'jpeg',
        width: w,
        height: h,
        sourceWidth: srcW,
        sourceHeight: srcH,
        quality: kReaderQuality,
      );
    }

    // 指定大小模式：原图已经达标或已经是指定的输出格式、又没要求缩尺寸 → 原样保留。
    // 自动模式不在此处放行：每张图先按 1600 / 82 重新编码，
    // 仅当重编码结果更大时才退回原图，避免大量已达标的小图被跳过而导致压缩效果不明显。
    // 强制 PNG/JPEG 时，只有输入本身就是该格式才直通；格式不同仍必须转换。
    // 漫画浏览优化：原图若不是手机硬件解码友好的基线 4:2:0（如旧漫画 4:4:4/渐进式/带元数据），
    // 或尺寸超过漫画长边，即使小于目标也必须重编码，不能原样直通继续卡顿。
    final browseReady =
        jpegProbe != null &&
        jpegProbe.reusable &&
        headerLong != null &&
        headerLong <=
            (options.maxLongEdge == null
                ? comicBrowseLongEdgeFor(headerLong)
                : math.min(
                    options.maxLongEdge!,
                    comicBrowseLongEdgeFor(headerLong),
                  ));
    if (!auto &&
        !(comicBrowse && !browseReady) &&
        !needsResize &&
        _formatAllowsPassthrough(options.format, input) &&
        input.length <= target &&
        _passthroughKeepsPrivacy(input, options, jpegProbe: jpegProbe)) {
      return CompressedImage(
        bytes: input,
        format: jpegPassthroughFormat,
        width: srcW,
        height: srcH,
        sourceWidth: srcW,
        sourceHeight: srcH,
        passthrough: true,
      );
    }

    // 准备可编码的底图：JPEG 不要 alpha 通道；透明区域铺白底。
    final img.Image work;
    if (wantPng) {
      work = oriented;
    } else {
      final opaque = oriented.hasAlpha ? _flattenOnWhite(oriented) : oriented;
      work = (opaque.numChannels == 3 && opaque.format == img.Format.uint8)
          ? opaque
          : opaque.convert(format: img.Format.uint8, numChannels: 3);
    }
    // 底图已经就绪，原始解码图不再需要。
    oriented = null;

    // 漫画浏览优化（指定大小模式）：先按漫画阅读规格规整一次（长边 ≤ 1600、
    // 基线 4:2:0、质量 85）；不超过目标就直接输出，超过目标再走下面的指定大小循环。
    // 这样即使每张目标很大，旧漫画页也不会以 4:4:4 原样直通而继续卡顿。
    if (comicBrowse && !auto) {
      final browseW = needsResize
          ? math.max(1, (srcW * (cap / longEdge)).round())
          : srcW;
      final browseH = needsResize
          ? math.max(1, (srcH * (cap / longEdge)).round())
          : srcH;
      final browseImg = (browseW == work.width && browseH == work.height)
          ? work
          : _resize(work, browseW, browseH, preset);
      if (wantPng) {
        final bytes = _encodePng(browseImg);
        if (bytes.length <= target) {
          return CompressedImage(
            bytes: bytes,
            format: 'png',
            width: browseW,
            height: browseH,
            sourceWidth: srcW,
            sourceHeight: srcH,
          );
        }
      } else {
        final normalized = _encodeComicJpegNoLarger(
          image: browseImg,
          input: input,
          compressedBudget: compressedBudget,
          exif: preservedExif,
          allowPassthrough:
              (!needsResize || _looksLikeWebp(input)) &&
              input.length <= target &&
              _passthroughKeepsPrivacy(input, options, jpegProbe: jpegProbe),
        );
        if (normalized.passthrough) {
          return CompressedImage(
            bytes: input,
            format: jpegPassthroughFormat,
            width: srcW,
            height: srcH,
            sourceWidth: srcW,
            sourceHeight: srcH,
            passthrough: true,
          );
        }
        if (normalized.bytes.length <= target) {
          return CompressedImage(
            bytes: normalized.bytes,
            format: 'jpeg',
            width: browseW,
            height: browseH,
            sourceWidth: srcW,
            sourceHeight: srcH,
            quality: normalized.quality,
          );
        }
      }
    }

    if (auto) {
      return _compressAuto(
        work: work,
        input: input,
        name: name,
        wantPng: wantPng,
        cap: cap,
        preset: preset,
        exif: preservedExif,
        options: options,
        srcW: srcW,
        srcH: srcH,
        longEdge: longEdge,
        jpegProbe: jpegProbe,
        comicBrowse: comicBrowse,
        compressedBudget: compressedBudget,
      );
    }

    var scale = needsResize ? cap / longEdge : 1.0;

    for (var pass = 0; pass < _maxPasses; pass++) {
      final w = math.max(1, (srcW * scale).round());
      final h = math.max(1, (srcH * scale).round());
      if (w < 8 || h < 8) {
        // 宽或高再缩会小于 8 像素，无法辨认内容，判定为无法达标。
        break;
      }
      final resized = (w == work.width && h == work.height)
          ? work
          : _resize(work, w, h, preset);

      if (wantPng) {
        // 先试无损 PNG；zlib 级别 9 耗时明显增加、体积收益有限，统一使用级别 6。
        final bytes = _encodePng(resized);
        if (bytes.length <= target) {
          return CompressedImage(
            bytes: bytes,
            format: 'png',
            width: w,
            height: h,
            sourceWidth: srcW,
            sourceHeight: srcH,
          );
        }
        // 无损 PNG 仍超出目标时，不透明图再尝试调色板减色（256 → 16 色）；
        // 漫画以线稿和网点为主，减色可显著减小体积。透明图不做减色，避免破坏透明通道；
        // 照片预设不做减色，避免破坏色彩过渡。
        if (!transparent && preset != ContentPreset.photo) {
          final palette = _encodePalettePngWithinTarget(
            resized,
            target,
            paletteQuantizer,
          );
          if (palette != null) {
            return CompressedImage(
              bytes: palette,
              format: 'png',
              width: w,
              height: h,
              sourceWidth: srcW,
              sourceHeight: srcH,
            );
          }
        }
        final factor = math.sqrt(target / bytes.length) * 0.96;
        scale *= factor.clamp(0.45, 0.9);
        continue;
      }

      final attempt = _encodeJpegWithinTarget(
        resized,
        target: target,
        minQuality: options.minQuality,
        allowBoost: pass == 0 && !needsResize,
        exif: preservedExif,
      );
      if (attempt.bytes != null) {
        return CompressedImage(
          bytes: attempt.bytes!,
          format: 'jpeg',
          width: w,
          height: h,
          sourceWidth: srcW,
          sourceHeight: srcH,
          quality: attempt.quality,
        );
      }
      // 质量降到下限仍超标：按面积比例估算缩放系数，重新来一轮。
      final factor = math.sqrt(target / attempt.floorSize) * 0.96;
      scale *= factor.clamp(0.45, 0.9);
    }

    throw StateError('目标大小过小，无法在该大小内完成压缩');
  }

  /// 按文件头尺寸估算解码后的像素缓冲，超过 [kMaxSafePixels] 直接抛错跳过。
  static void _checkPixelBudget((int, int)? dims) {
    if (dims != null) {
      final (w, h) = dims;
      if (w <= 0 || h <= 0 || w > kMaxSafePixels ~/ h) {
        _throwTooLarge(w, h);
      }
      return;
    }
    // 文件头无法识别（例如部分 TIFF 变体）：由解码器的 defaultMaxPixels 兜底，
    // decodeImage 超限时会抛错，外层统一翻译成「无法解码」提示。
  }

  static void _throwTooLarge(int w, int h) {
    final mp = (w * h / 1000000).toStringAsFixed(1);
    throw FormatException('图片尺寸过大（$w×$h，约 $mp 百万像素），为免内存不足已跳过，原图保留');
  }

  /// 自动模式默认的长边上限（按内容预设）。
  static int autoLongEdgeFor(ContentPreset preset) => switch (preset) {
    ContentPreset.photo => kPhotoAutoLongEdge,
    ContentPreset.comic => kComicAutoLongEdge,
    ContentPreset.general => kAutoLongEdge,
  };

  /// 漫画浏览优化的长边上限（按原图长边自适应）：高清原页用 2560，其余用 1600。
  static int comicBrowseLongEdgeFor(int sourceLongEdge) =>
      sourceLongEdge >= kComicHiResMinSource
          ? kComicHiResLongEdge
          : kComicAutoLongEdge;

  /// 自动模式使用的 JPEG 质量（按内容预设）。
  static int autoQualityFor(ContentPreset preset) => switch (preset) {
    ContentPreset.photo => kPhotoAutoQuality,
    ContentPreset.comic => kComicAutoQuality,
    ContentPreset.general => kAutoQuality,
  };

  /// 从文件头直接读宽高（PNG / JPEG / GIF / BMP / WebP），不解码像素；认不出返回 null。
  static (int, int)? readImageDimensions(Uint8List b) {
    if (b.length >= 24 &&
        b[0] == 0x89 &&
        b[1] == 0x50 &&
        b[2] == 0x4E &&
        b[3] == 0x47) {
      final w = (b[16] << 24) | (b[17] << 16) | (b[18] << 8) | b[19];
      final h = (b[20] << 24) | (b[21] << 16) | (b[22] << 8) | b[23];
      if (w > 0 && h > 0) return (w, h);
      return null;
    }
    if (b.length >= 10 && b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46) {
      final w = b[6] | (b[7] << 8);
      final h = b[8] | (b[9] << 8);
      if (w > 0 && h > 0) return (w, h);
      return null;
    }
    if (b.length >= 26 && b[0] == 0x42 && b[1] == 0x4D) {
      final w = b[18] | (b[19] << 8) | (b[20] << 16) | (b[21] << 24);
      var h = b[22] | (b[23] << 8) | (b[24] << 16) | (b[25] << 24);
      if (h < 0) h = -h;
      if (w > 0 && h > 0) return (w, h);
      return null;
    }
    // WebP：RIFF 容器，偏移 12 起是 WEBP 块（VP8X 扩展 / VP8 有损 / VP8L 无损）。
    if (b.length >= 20 &&
        b[0] == 0x52 &&
        b[1] == 0x49 &&
        b[2] == 0x46 &&
        b[3] == 0x46 &&
        b[8] == 0x57 &&
        b[9] == 0x45 &&
        b[10] == 0x42 &&
        b[11] == 0x50) {
      final fourcc = (b[12] << 24) | (b[13] << 16) | (b[14] << 8) | b[15];
      int? w;
      int? h;
      if (fourcc == 0x56503858 && b.length >= 30) {
        // 'VP8X'：画布宽高为 24 位小端存储的「实际值 - 1」。
        w = 1 + (b[24] | (b[25] << 8) | (b[26] << 16));
        h = 1 + (b[27] | (b[28] << 8) | (b[29] << 16));
      } else if (fourcc == 0x56503820 && b.length >= 30) {
        // 'VP8 '：有损。关键帧起始码 9D 01 2A 后是 14 位宽高。
        if (b[23] == 0x9D && b[24] == 0x01 && b[25] == 0x2A) {
          w = (b[26] | (b[27] << 8)) & 0x3FFF;
          h = (b[28] | (b[29] << 8)) & 0x3FFF;
        }
      } else if (fourcc == 0x5650384C && b.length >= 25) {
        // 'VP8L'：无损。0x2F 签名后 32 位小端中依次是 14 位宽、14 位高（均为实际值 - 1）。
        if (b[20] == 0x2F) {
          final bits = b[21] | (b[22] << 8) | (b[23] << 16) | (b[24] << 24);
          w = (bits & 0x3FFF) + 1;
          h = ((bits >> 14) & 0x3FFF) + 1;
        }
      }
      if (w != null && h != null && w > 0 && h > 0) return (w, h);
      return null;
    }
    if (b.length >= 4 && b[0] == 0xFF && b[1] == 0xD8) {
      var i = 2;
      while (i + 8 < b.length) {
        if (b[i] != 0xFF) {
          i++;
          continue;
        }
        final marker = b[i + 1];
        if (marker == 0xFF) {
          i++;
          continue;
        }
        if (marker == 0xD8 ||
            marker == 0x01 ||
            (marker >= 0xD0 && marker <= 0xD7)) {
          i += 2;
          continue;
        }
        if (marker == 0xDA || marker == 0xD9) break; // 进入压缩数据 / 文件结束
        final len = (b[i + 2] << 8) | b[i + 3];
        if (len < 2) break;
        final isSof =
            (marker >= 0xC0 && marker <= 0xC3) ||
            (marker >= 0xC5 && marker <= 0xC7) ||
            (marker >= 0xC9 && marker <= 0xCB) ||
            (marker >= 0xCD && marker <= 0xCF);
        if (isSof && i + 9 < b.length) {
          final h = (b[i + 5] << 8) | b[i + 6];
          final w = (b[i + 7] << 8) | b[i + 8];
          if (w > 0 && h > 0) return (w, h);
          return null;
        }
        i += 2 + len;
      }
    }
    return null;
  }

  /// 调色板减色：从 256 色逐档往下试，找出能装进目标的最大色数；都不行返回 null。
  static Uint8List? _encodePalettePngWithinTarget(
    img.Image im,
    int target,
    img.QuantizeMethod method,
  ) {
    for (final colors in const [256, 128, 64, 32, 16]) {
      try {
        final reduced = img.quantize(
          im,
          numberOfColors: colors,
          // 默认 octree：实测比 neuralNet 编码更快、PNG 体积更小，画质指标接近，
          // 避免同一张图因量化结果偏大而被迫继续减色。基准工具可切换 neuralNet 对比。
          method: method,
        );
        final bytes = _encodePng(reduced);
        if (bytes.length <= target) return bytes;
      } catch (_) {
        // 极端情况量化失败：换下一档或退回缩尺寸
      }
    }
    return null;
  }

  /// 自动模式：按固定清晰度标准压一次就出结果。
  static CompressedImage _compressAuto({
    required img.Image work,
    required Uint8List input,
    required String name,
    required bool wantPng,
    required int? cap,
    required ContentPreset preset,
    required img.ExifData? exif,
    required CompressionOptions options,
    required int srcW,
    required int srcH,
    required int longEdge,
    _JpegProbe? jpegProbe,
    required bool comicBrowse,
    int? compressedBudget,
  }) {
    final needsResize = cap != null && longEdge > cap;
    var w = srcW;
    var h = srcH;
    img.Image resized = work;
    if (needsResize) {
      final scale = cap / longEdge;
      w = math.max(1, (srcW * scale).round());
      h = math.max(1, (srcH * scale).round());
      resized = _resize(work, w, h, preset);
    }

    if (wantPng) {
      final bytes = _encodePng(resized);
      // 缩放/转码后反而更大时（极少见）原样保留；原图含元数据且用户未全部允许保留时除外。
      // 强制 PNG 时不能回退成原图：否则 JPEG 字节会被按 .png 文件名保留下来。
      if (!needsResize &&
          options.format != OutputFormat.png &&
          bytes.length >= input.length &&
          _passthroughKeepsPrivacy(input, options, jpegProbe: jpegProbe)) {
        return CompressedImage(
          bytes: input,
          format: _passthroughFormat(name, input),
          width: srcW,
          height: srcH,
          sourceWidth: srcW,
          sourceHeight: srcH,
          passthrough: true,
        );
      }
      return CompressedImage(
        bytes: bytes,
        format: 'png',
        width: w,
        height: h,
        sourceWidth: srcW,
        sourceHeight: srcH,
      );
    }

    final quality = autoQualityFor(preset);
    // WebP 原页即使尺寸超标也允许在「降到 q70 仍比原图大」时原样保留（见 _looksLikeWebp）。
    final canKeepOriginal =
        (!needsResize || (comicBrowse && _looksLikeWebp(input))) &&
        _passthroughKeepsPrivacy(input, options, jpegProbe: jpegProbe);
    // 漫画浏览优化下，原图若是 4:4:4/渐进式/带元数据的 JPEG，优先规整成基线 4:2:0；
    // 但规整后如果反而更大，先逐档降质量尝试；仍不更小则原样保留，绝不越压越大。
    Uint8List bytes;
    var outQuality = quality;
    if (comicBrowse) {
      final normalized = _encodeComicJpegNoLarger(
        image: resized,
        input: input,
        compressedBudget: compressedBudget,
        exif: exif,
        allowPassthrough: canKeepOriginal,
      );
      if (normalized.passthrough) {
        return CompressedImage(
          bytes: input,
          format: _passthroughFormat(name, input),
          width: srcW,
          height: srcH,
          sourceWidth: srcW,
          sourceHeight: srcH,
          passthrough: true,
        );
      }
      bytes = normalized.bytes;
      outQuality = normalized.quality;
    } else {
      bytes = _encodeJpeg(resized, quality, exif: exif);
      // 重编码后体积反而更大（原图已是高压缩 JPEG，或很小的 PNG / BMP / WebP 转为 JPEG 后变大）：
      // 尺寸未超限时保留原图，避免输出比输入更大。
      if (canKeepOriginal &&
          (compressedBudget != null
              ? deflateZipRaw(bytes).length >= compressedBudget
              : bytes.length >= input.length)) {
        return CompressedImage(
          bytes: input,
          format: _passthroughFormat(name, input),
          width: srcW,
          height: srcH,
          sourceWidth: srcW,
          sourceHeight: srcH,
          passthrough: true,
        );
      }
    }
    return CompressedImage(
      bytes: bytes,
      format: 'jpeg',
      width: w,
      height: h,
      sourceWidth: srcW,
      sourceHeight: srcH,
      quality: outQuality,
    );
  }

  static _JpegAttempt _encodeJpegWithinTarget(
    img.Image im, {
    required int target,
    required int minQuality,
    required bool allowBoost,
    img.ExifData? exif,
  }) {
    const baseQuality = 82;
    final first = _encodeJpeg(im, baseQuality, exif: exif);
    if (first.length <= target) {
      if (!allowBoost || first.length >= target * 0.9) {
        return _JpegAttempt(first, baseQuality, first.length);
      }
      // 还有不少余量：依次试更高的画质档 92 → 95，能装下就用更高画质
      // （体积随质量单调上升，一旦超标即可停止向上尝试）。
      var best = first;
      var bestQ = baseQuality;
      for (final q in const [92, _maxQuality]) {
        if (q <= baseQuality) continue;
        final hi = _encodeJpeg(im, q, exif: exif);
        if (hi.length > target) break;
        best = hi;
        bestQ = q;
        if (hi.length >= target * 0.9) break;
      }
      return _JpegAttempt(best, bestQ, best.length);
    }

    final floor = _encodeJpeg(im, minQuality, exif: exif);
    if (floor.length > target) {
      return _JpegAttempt(null, minQuality, floor.length);
    }

    // 区间 [minQuality, 82]：一边 ≤ 目标、一边 > 目标，按体积比例插值逼近。
    var lo = minQuality;
    var sLo = floor.length;
    var hi = baseQuality;
    var sHi = first.length;
    var best = floor;
    var bestQ = minQuality;
    for (var i = 0; i < 5 && hi - lo > 1; i++) {
      var q = lo + ((target - sLo) * (hi - lo) / (sHi - sLo)).round();
      if (q <= lo) q = lo + 1;
      if (q >= hi) q = hi - 1;
      final enc = _encodeJpeg(im, q, exif: exif);
      if (enc.length <= target) {
        best = enc;
        bestQ = q;
        lo = q;
        sLo = enc.length;
        if (enc.length >= target * 0.93) break; // 已经贴得够近
      } else {
        hi = q;
        sHi = enc.length;
      }
    }
    if (best.length > target) {
      // 兜底：保证返回的字节一定不超过目标，否则交给调用方缩尺寸。
      return _JpegAttempt(null, minQuality, floor.length);
    }
    return _JpegAttempt(best, bestQ, floor.length);
  }

  /// 漫画页规整为基线 4:2:0。若按默认画质 85 重编码反而比原图更大，
  /// 逐档降质量降到 [kComicNoLargerMinQuality]（70）；仍压不小且允许保留原图时，
  /// 返回原图直通（不再为省几个百分点把 WebP 等已高压缩的原图硬降到 q30）。
  /// 必须重编码（缩尺寸 / 清元数据，[allowPassthrough] 为 false）时，才继续往下降到 30，
  /// 尽量避免输出比原图更大。
  static ({Uint8List bytes, int quality, bool passthrough})
  _encodeComicJpegNoLarger({
    required img.Image image,
    required Uint8List input,
    int? compressedBudget,
    required img.ExifData? exif,
    required bool allowPassthrough,
  }) {
    // 同一单位比较：源条目在压缩包里是 Deflate 压缩时，就拿候选字节压缩后的
    // 大小和源条目的 compressedSize 比；否则直接比 JPEG 字节本身。
    final useZipBudget = compressedBudget != null;
    int measure(List<int> bytes) =>
        useZipBudget ? deflateZipRaw(bytes).length : bytes.length;
    final limit = useZipBudget ? compressedBudget : input.length;

    final first = _encodeJpeg(image, kComicAutoQuality, exif: exif);
    if (measure(first) <= limit) {
      return (bytes: first, quality: kComicAutoQuality, passthrough: false);
    }
    var smallest = first;
    var smallestMeasure = measure(first);
    var smallestQ = kComicAutoQuality;

    // 第一段：只降到质量下限（78 → 70）。
    for (final q in const [78, kComicNoLargerMinQuality]) {
      final candidate = _encodeJpeg(image, q, exif: exif);
      final m = measure(candidate);
      if (m <= limit) {
        return (bytes: candidate, quality: q, passthrough: false);
      }
      if (m < smallestMeasure) {
        smallest = candidate;
        smallestMeasure = m;
        smallestQ = q;
      }
    }
    if (allowPassthrough) {
      // 到下限还比原图大：原样保留，不牺牲画质换那点体积。
      return (bytes: input, quality: 0, passthrough: true);
    }
    // 第二段：必须重编码，继续往下降，尽量不越压越大。
    for (final q in const [62, 55, 48, 42, 36, 30]) {
      final candidate = _encodeJpeg(image, q, exif: exif);
      final m = measure(candidate);
      if (m <= limit) {
        return (bytes: candidate, quality: q, passthrough: false);
      }
      if (m < smallestMeasure) {
        smallest = candidate;
        smallestMeasure = m;
        smallestQ = q;
      }
    }
    // 不可原样保留时取最小档并记录真实质量。
    return (bytes: smallest, quality: smallestQ, passthrough: false);
  }

  /// 编码基线 JPEG。统一使用 4:2:0（体积更小，手机硬件解码器原生支持，翻页更快）。
  /// [exif] 非空时写回已重置方向标签的 EXIF；为空时清空元数据。
  static Uint8List _encodeJpeg(
    img.Image im,
    int quality, {
    img.JpegChroma chroma = img.JpegChroma.yuv420,
    img.ExifData? exif,
  }) {
    debugJpegEncodeCount++;
    _stripMetadata(im);
    if (exif != null) im.exif = _cloneExif(exif);
    return img.encodeJpg(im, quality: quality, chroma: chroma);
  }

  // EXIF 标签分类：按用户勾选的白名单拷贝，未勾选的标签一律丢弃。
  static const Set<int> _timeIfd0Tags = {0x0132};
  static const Set<int> _timeExifTags = {
    0x9003, 0x9004, // DateTimeOriginal / DateTimeDigitized
    0x9010, 0x9011, 0x9012, // OffsetTime*
    0x9290, 0x9291, 0x9292, // SubSecTime*
  };
  static const Set<int> _cameraIfd0Tags = {0x010F, 0x0110}; // Make / Model
  static const Set<int> _cameraExifTags = {
    0x829A, 0x829D, 0x8822, 0x8827, 0x8830, 0x8832, // 曝光/光圈/ISO
    0x9000, 0x9101, 0x9102, // ExifVersion / 色彩分量 / 压缩位数
    0x9201,
    0x9202,
    0x9203,
    0x9204,
    0x9205,
    0x9206,
    0x9207,
    0x9208,
    0x9209,
    0x920A,
    0x9214,
    0xA000, 0xA001, 0xA20E, 0xA20F, 0xA210, 0xA215, 0xA217, // 色彩空间/焦平面/感光方式
    0xA401,
    0xA402,
    0xA403,
    0xA404,
    0xA405,
    0xA406,
    0xA407,
    0xA408,
    0xA409,
    0xA40A,
    0xA40C,
    0xA432, 0xA433, 0xA434, // 镜头型号等（不含镜头序列号）
  };
  // EXIF 内部指针、缩略图偏移与方向标签：不参与白名单拷贝，由写出逻辑自动维护。
  static const Set<int> _exifStructuralTags = {
    0x8769,
    0x8825,
    0xA005,
    0x0201,
    0x0202,
    0x0112,
  };

  static img.ExifData _cloneExif(img.ExifData exif) {
    final copy = img.ExifData();
    for (final entry in exif.directories.entries) {
      final dst = img.IfdDirectory();
      final src = entry.value;
      for (final tag in src.keys) {
        final value = src[tag];
        if (value != null) dst[tag] = value.clone();
      }
      for (final sub in src.sub.directories.entries) {
        final subDst = img.IfdDirectory();
        for (final tag in sub.value.keys) {
          final value = sub.value[tag];
          if (value != null) subDst[tag] = value.clone();
        }
        dst.sub[sub.key] = subDst;
      }
      copy[entry.key] = dst;
    }
    final thumb = exif.thumbnailData;
    if (thumb != null) copy.thumbnailData = Uint8List.fromList(thumb);
    return copy;
  }

  /// 按选项决定保留哪些 EXIF：只有总开关开启、命中可选年份且至少勾选一项时才返回筛选后的副本。
  ///
  /// 未勾选的标签（如 GPS 坐标、设备/镜头序列号、MakerNote、用户注释）不会写入输出；
  /// 方向标签重置为 1，缩略图始终移除。全部关闭或年份不匹配时返回 null 走清除逻辑。
  static img.ExifData? _preserveExif(
    img.ExifData? exif,
    CompressionOptions options,
  ) {
    if (!options.keepExif || exif == null || exif.isEmpty) return null;
    if (!options.keepExifTime &&
        !options.keepExifCamera &&
        !options.keepExifGps &&
        !options.keepExifOther) {
      return null;
    }
    final year = options.keepExifYear;
    if (year != null) {
      final date = _exifDateString(exif);
      final shotYear = date != null && date.length >= 4
          ? int.tryParse(date.substring(0, 4))
          : null;
      if (shotYear != year) return null;
    }

    final srcIfd0 = exif.directories['ifd0'];
    final srcExif = srcIfd0?.sub.directories['exif'];
    final out = img.ExifData();
    var copiedAny = false;

    void copySelected(
      img.IfdDirectory? src,
      img.IfdDirectory dst,
      Set<int> selected,
      Set<int> known,
    ) {
      if (src == null) return;
      for (final tag in src.keys) {
        if (!selected.contains(tag)) continue;
        final value = src[tag];
        if (value == null) continue;
        dst[tag] = value.clone();
        copiedAny = true;
      }
    }

    void copyOther(
      img.IfdDirectory? src,
      img.IfdDirectory dst,
      Set<int> known,
    ) {
      if (src == null || !options.keepExifOther) return;
      for (final tag in src.keys) {
        if (known.contains(tag) || _exifStructuralTags.contains(tag)) continue;
        final value = src[tag];
        if (value == null) continue;
        dst[tag] = value.clone();
        copiedAny = true;
      }
    }

    const knownIfd0 = {..._timeIfd0Tags, ..._cameraIfd0Tags};
    const knownExif = {..._timeExifTags, ..._cameraExifTags};

    if (options.keepExifTime) {
      copySelected(srcIfd0, out.imageIfd, _timeIfd0Tags, knownIfd0);
      copySelected(srcExif, out.exifIfd, _timeExifTags, knownExif);
    }
    if (options.keepExifCamera) {
      copySelected(srcIfd0, out.imageIfd, _cameraIfd0Tags, knownIfd0);
      copySelected(srcExif, out.exifIfd, _cameraExifTags, knownExif);
    }
    if (options.keepExifGps) {
      final srcGps = srcIfd0?.sub.directories['gps'];
      if (srcGps != null) {
        for (final tag in srcGps.keys) {
          final value = srcGps[tag];
          if (value == null) continue;
          out.gpsIfd[tag] = value.clone();
          copiedAny = true;
        }
      }
    }
    if (options.keepExifOther) {
      copyOther(srcIfd0, out.imageIfd, knownIfd0);
      copyOther(srcExif, out.exifIfd, knownExif);
      final srcInterop = srcIfd0?.sub.directories['interop'];
      if (srcInterop != null) {
        for (final tag in srcInterop.keys) {
          final value = srcInterop[tag];
          if (value == null) continue;
          out.interopIfd[tag] = value.clone();
          copiedAny = true;
        }
      }
    }
    if (!copiedAny) return null;
    // 像素已经旋正，方向必须为 1，避免相册再次旋转。
    out.imageIfd.orientation = 1;
    out.thumbnailData = null;
    return out;
  }

  /// 依次读取 DateTimeOriginal / DateTimeDigitized / DateTime。
  static String? _exifDateString(img.ExifData exif) {
    final ifd0 = exif.directories['ifd0'];
    if (ifd0 == null) return null;
    final exifIfd = ifd0.sub.directories['exif'];
    final original = exifIfd?[0x9003]?.toString();
    if (original != null && original.isNotEmpty) return original;
    final digitized = exifIfd?[0x9004]?.toString();
    if (digitized != null && digitized.isNotEmpty) return digitized;
    final fallback = ifd0[0x0132]?.toString();
    return (fallback != null && fallback.isNotEmpty) ? fallback : null;
  }

  static Uint8List _encodePng(img.Image im, {int level = 6}) {
    _stripMetadata(im);
    return img.encodePng(im, level: level);
  }

  /// 编码前清掉解码时带进来的 EXIF / ICC 等元数据：
  /// 一来避免把拍摄位置等隐私信息带进输出，二来重编码后的像素已经变了，
  /// 沿用旧的色彩配置或方向标记反而可能让图片显示异常。
  static void _stripMetadata(img.Image im) {
    im.exif = img.ExifData();
    im.iccProfile = null;
  }

  static bool _looksLikeJpeg(Uint8List input) =>
      input.length >= 2 && input[0] == 0xFF && input[1] == 0xD8;

  static bool _looksLikePng(Uint8List input) =>
      input.length >= 8 &&
      input[0] == 0x89 &&
      input[1] == 0x50 &&
      input[2] == 0x4E &&
      input[3] == 0x47;

  /// 原图是否为 WebP（RIFF....WEBP）。WebP 本身压缩率高，转 JPEG 想更小只能靠降质量；
  /// 漫画浏览优化里这类原页即使尺寸超标，也不为了缩小而把它降到 q70 以下。
  static bool _looksLikeWebp(Uint8List input) =>
      input.length >= 12 &&
      input[0] == 0x52 &&
      input[1] == 0x49 &&
      input[2] == 0x46 &&
      input[3] == 0x46 &&
      input[8] == 0x57 &&
      input[9] == 0x45 &&
      input[10] == 0x42 &&
      input[11] == 0x50;

  /// 指定大小模式下，输出格式与输入实际字节格式一致时才允许原样直通。
  static bool _formatAllowsPassthrough(OutputFormat format, Uint8List input) {
    return switch (format) {
      OutputFormat.auto => true,
      OutputFormat.png => _looksLikePng(input),
      OutputFormat.jpeg => _looksLikeJpeg(input),
    };
  }

  /// 原样复用输入字节时确定输出格式：以字节实际内容为准，文件名扩展名被误标时纠正。
  static String _passthroughFormat(String name, Uint8List input) {
    final ext = extensionOf(name).replaceFirst('.', '');
    if (_looksLikeJpeg(input) && !kJpegExtensions.contains('.$ext')) {
      return 'jpeg';
    }
    if (_looksLikePng(input) && ext != 'png') return 'png';
    return ext;
  }

  /// 原样保留（passthrough）是否会绕过用户关闭/限定的 EXIF 清理。
  ///
  /// - 原文件不含元数据：可以安全原样保留；
  /// - 原文件含元数据：只有用户明确勾选了全部 EXIF 分类且不按年份筛选时才允许原样保留，
  ///   否则必须重新编码，避免默认关闭或只保留拍摄时间时把 GPS、序列号等一起带出去。
  static bool _passthroughKeepsPrivacy(
    Uint8List input,
    CompressionOptions options, {
    _JpegProbe? jpegProbe,
  }) {
    if (!_hasMetadata(input, jpegProbe: jpegProbe)) return true;
    return options.keepExif &&
        options.keepExifTime &&
        options.keepExifCamera &&
        options.keepExifGps &&
        options.keepExifOther &&
        options.keepExifYear == null;
  }

  /// 判断文件是否可能带有 EXIF / ICC / 文本注释等元数据。
  /// 无法廉价确认的 TIFF 一律按“可能含元数据”处理，宁可多编码一次也不泄漏隐私。
  static bool _hasMetadata(Uint8List b, {_JpegProbe? jpegProbe}) {
    // JPEG
    if (b.length >= 2 && b[0] == 0xFF && b[1] == 0xD8) {
      return (jpegProbe ?? _probeJpeg(b)).hasMetadata;
    }
    // PNG：扫描块类型，eXIf / iCCP / tEXt / zTXt / iTXt 都视为元数据。
    if (b.length >= 8 &&
        b[0] == 0x89 &&
        b[1] == 0x50 &&
        b[2] == 0x4E &&
        b[3] == 0x47) {
      var i = 8;
      while (i + 12 <= b.length) {
        final len =
            (b[i] << 24) | (b[i + 1] << 16) | (b[i + 2] << 8) | b[i + 3];
        final type = String.fromCharCodes(b.sublist(i + 4, i + 8));
        if (type == 'eXIf' ||
            type == 'iCCP' ||
            type == 'tEXt' ||
            type == 'zTXt' ||
            type == 'iTXt') {
          return true;
        }
        if (type == 'IEND') break;
        if (len < 0 || i + 12 + len > b.length) break;
        i += 12 + len;
      }
      return false;
    }
    // WebP：RIFF 中的 EXIF / XMP / ICCP 块。
    if (b.length >= 20 &&
        b[0] == 0x52 &&
        b[1] == 0x49 &&
        b[2] == 0x46 &&
        b[3] == 0x46 &&
        b[8] == 0x57 &&
        b[9] == 0x45 &&
        b[10] == 0x42 &&
        b[11] == 0x50) {
      var i = 12;
      while (i + 8 <= b.length) {
        final type = String.fromCharCodes(b.sublist(i, i + 4));
        final len =
            b[i + 4] | (b[i + 5] << 8) | (b[i + 6] << 16) | (b[i + 7] << 24);
        if (type == 'EXIF' || type == 'XMP ' || type == 'ICCP') return true;
        if (len < 0) break;
        i += 8 + len + (len & 1);
      }
      return false;
    }
    // TIFF：可能包含完整 EXIF/GPS，按含元数据处理。
    if (b.length >= 4 &&
        ((b[0] == 0x49 && b[1] == 0x49 && b[2] == 0x2A && b[3] == 0x00) ||
            (b[0] == 0x4D && b[1] == 0x4D && b[2] == 0x00 && b[3] == 0x2A))) {
      return true;
    }
    return false;
  }

  /// 亮度量化表平均值达到该阈值时，认为 JPEG 已经被压得很狠（接近质量 60 以下），
  /// 自动模式重编码通常不会更小，直接原样保留。取值偏保守，避免误跳高质量原图。
  static const double _alreadyTightJpegLumaQuantAvg = 45.0;

  /// 只读 JPEG 的文件头标记，判断能否在「阅读优化」里原样复用：
  /// - 标准基线编码（SOF0，Huffman 编码的 8 位顺序式）；
  /// - 4:2:0 色度采样（Y 2×2、Cb/Cr 1×1；单通道灰度图没有色度，也算合格）；
  /// - 不含 EXIF / XMP / ICC / 注释等需要清理的元数据。
  /// 完整解码后再复用的判断容易漏掉这些条件，这里按 JPEG 标准逐段扫描，遇到 SOF 才下结论。
  static _JpegProbe _probeJpeg(Uint8List bytes) {
    if (bytes.length < 4 || bytes[0] != 0xFF || bytes[1] != 0xD8) {
      return const _JpegProbe(false, 0, true, false);
    }
    var i = 2;
    var sof = 0;
    var hasMetadata = false;
    var sampling420 = false;
    final quantAvgs = <int, double>{};
    var lumaTq = 0;
    while (i + 1 < bytes.length) {
      if (bytes[i] != 0xFF) {
        i++;
        continue;
      }
      final marker = bytes[i + 1];
      if (marker == 0xFF) {
        i++;
        continue;
      }
      // 无长度字段的标记（填充、RST、SOI/EOI）。
      if (marker == 0xD8 ||
          marker == 0x01 ||
          (marker >= 0xD0 && marker <= 0xD7)) {
        i += 2;
        continue;
      }
      if (marker == 0xD9) break;
      if (i + 3 >= bytes.length) break;
      final len = (bytes[i + 2] << 8) | bytes[i + 3];
      if (len < 2 || i + 2 + len > bytes.length) break;
      if (marker == 0xDA) break; // SOS：进入熵编码数据，段头扫描结束
      if (marker == 0xE0 || marker == 0xEE) {
        // APP0（JFIF）/ APP14（Adobe）：解码所需的结构信息，不属于要清理的元数据。
      } else if (marker >= 0xE0 && marker <= 0xEF) {
        // APP1（EXIF/XMP）、APP2（ICC）、APP13 等一律视为需要清理的元数据。
        hasMetadata = true;
      } else if (marker == 0xFE) {
        hasMetadata = true; // COM 注释
      } else if (marker == 0xDB) {
        // 定义量化表（DQT）：按表号记录系数平均值，避免假设表 0 一定是亮度表。
        var p = i + 4;
        final end = i + 2 + len;
        while (p + 1 <= end && p < bytes.length) {
          final pq = bytes[p] >> 4;
          final tq = bytes[p] & 0x0F;
          p++;
          final step = pq == 0 ? 1 : 2;
          if (p + 64 * step > end || p + 64 * step > bytes.length) break;
          var sum = 0;
          for (var k = 0; k < 64; k++) {
            final v = pq == 0
                ? bytes[p + k]
                : (bytes[p + k * 2] << 8) | bytes[p + k * 2 + 1];
            sum += v;
          }
          quantAvgs[tq] = sum / 64.0;
          p += 64 * step;
        }
      } else if (_isSofMarker(marker)) {
        sof = marker;
        if (marker == 0xC0 && len >= 8 && i + 9 < bytes.length) {
          final comps = bytes[i + 9];
          if (comps == 1) {
            sampling420 = true; // 灰度图没有色度采样
            if (len >= 11 && i + 12 < bytes.length) {
              lumaTq = bytes[i + 12];
            }
          } else if (comps == 3 && len >= 17 && i + 18 < bytes.length) {
            final y = bytes[i + 11];
            lumaTq = bytes[i + 12];
            final cb = bytes[i + 14];
            final cr = bytes[i + 17];
            sampling420 = y == 0x22 && cb == 0x11 && cr == 0x11;
          }
        }
      }
      i += 2 + len;
    }
    return _JpegProbe(
      true,
      sof,
      hasMetadata,
      sampling420,
      lumaQuantAvg: quantAvgs[lumaTq] ?? quantAvgs[0] ?? 0,
    );
  }

  static bool _isSofMarker(int m) =>
      (m >= 0xC0 && m <= 0xC3) ||
      (m >= 0xC5 && m <= 0xC7) ||
      (m >= 0xC9 && m <= 0xCB) ||
      (m >= 0xCD && m <= 0xCF);

  /// 缩小图片：降幅大（≤ 75%）统一用 area average（快且抗锯齿）；
  /// 轻度缩小时漫画用 cubic 保留线条与文字锐度，其余用线性插值。
  static img.Image _resize(img.Image src, int w, int h, ContentPreset preset) {
    final ratio = w / src.width;
    final interpolation = ratio <= 0.75
        ? img.Interpolation.average
        : preset == ContentPreset.comic
        ? img.Interpolation.cubic
        : img.Interpolation.linear;
    return img.copyResize(
      src,
      width: w,
      height: h,
      interpolation: interpolation,
    );
  }

  /// 图片里是否有真正透明的像素（alpha 通道全不透明时不算）。
  static bool _hasTransparency(img.Image image) {
    if (!image.hasAlpha) return false;
    final maxValue = image.maxChannelValue;
    for (final pixel in image) {
      if (pixel.a < maxValue) return true;
    }
    return false;
  }

  /// 透明图铺到白底上，转成 3 通道。
  static img.Image _flattenOnWhite(img.Image src) {
    // 先统一成 8 位 RGBA：16 位 PNG 的通道值是 0–65535，直接写进 8 位输出会溢出成乱色。
    final s = (src.format == img.Format.uint8 && src.maxChannelValue == 255)
        ? src
        : src.convert(format: img.Format.uint8, numChannels: 4);
    final out = img.Image(width: s.width, height: s.height, numChannels: 3);
    for (var y = 0; y < s.height; y++) {
      for (var x = 0; x < s.width; x++) {
        final p = s.getPixel(x, y);
        final alpha = p.a / 255.0;
        final inv = 1.0 - alpha;
        out.setPixelRgb(
          x,
          y,
          (p.r * alpha + 255 * inv).round(),
          (p.g * alpha + 255 * inv).round(),
          (p.b * alpha + 255 * inv).round(),
        );
      }
    }
    return out;
  }
}
