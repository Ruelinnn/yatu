import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:zip_squeezer/core/models.dart';
import 'package:zip_squeezer/core/target_compressor.dart';

img.Image _sampleImage(int width, int height) {
  final im = img.Image(width: width, height: height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      im.setPixelRgb(
        x,
        y,
        (40 + 180 * x / width).round(),
        (60 + 150 * y / height).round(),
        (200 - 120 * x / width).round(),
      );
    }
  }
  return im;
}

img.Image _sample() => _sampleImage(500, 600);

void main() {
  test('自动模式：低质量标准 JPEG 直接复用，不重复编码', () {
    final input = img.encodeJpg(_sample(), quality: 55, chroma: img.JpegChroma.yuv420);
    TargetCompressor.debugJpegEncodeCount = 0;
    final out = TargetCompressor.compressToTarget(
      input,
      name: 'low.jpg',
      options: const CompressionOptions(
        targetBytes: 1,
        autoTarget: true,
        preset: ContentPreset.comic,
      ),
    );
    expect(out.passthrough, isTrue);
    expect(out.bytes, same(input));
    expect(TargetCompressor.debugJpegEncodeCount, 0);
  });

  test('自动模式：正常质量 JPEG 仍会重新编码', () {
    final input = img.encodeJpg(_sample(), quality: 85, chroma: img.JpegChroma.yuv420);
    TargetCompressor.debugJpegEncodeCount = 0;
    TargetCompressor.compressToTarget(
      input,
      name: 'normal.jpg',
      options: const CompressionOptions(
        targetBytes: 1,
        autoTarget: true,
        preset: ContentPreset.comic,
      ),
    );
    // 结果可能因重编码更大而回退原图，但必须先真正执行过编码。
    expect(TargetCompressor.debugJpegEncodeCount, greaterThan(0));
  });

  test('自动模式：低质量但带 EXIF 的 JPEG 不得跳过，必须重新编码清元数据', () {
    final im = _sample();
    final exif = img.ExifData();
    exif.gpsIfd.gpsLatitudeRef = 'N';
    exif.gpsIfd.gpsLatitude = 23.5;
    exif.gpsIfd.gpsLongitudeRef = 'E';
    exif.gpsIfd.gpsLongitude = 116.5;
    im.exif = exif;
    final input = img.encodeJpg(im, quality: 55, chroma: img.JpegChroma.yuv420);
    TargetCompressor.debugJpegEncodeCount = 0;
    final out = TargetCompressor.compressToTarget(
      input,
      name: 'private-low.jpg',
      options: const CompressionOptions(
        targetBytes: 1,
        autoTarget: true,
        preset: ContentPreset.comic,
      ),
    );
    expect(out.passthrough, isFalse);
    expect(TargetCompressor.debugJpegEncodeCount, greaterThan(0));
  });

  test('自动模式：强制 PNG 时，低质量 JPEG 不得按 JPEG 原样复用', () {
    final input = img.encodeJpg(_sample(), quality: 55, chroma: img.JpegChroma.yuv420);
    TargetCompressor.debugJpegEncodeCount = 0;
    final out = TargetCompressor.compressToTarget(
      input,
      name: 'low.png',
      options: const CompressionOptions(
        targetBytes: 1,
        autoTarget: true,
        format: OutputFormat.png,
        preset: ContentPreset.comic,
      ),
    );
    expect(out.passthrough, isFalse);
    expect(out.format, 'png');
    expect(out.bytes, isNot(same(input)));
  });

  test('自动模式：尺寸超过长边上限的低质量 JPEG 仍需缩放处理', () {
    final input = img.encodeJpg(
      _sampleImage(1800, 1200),
      quality: 55,
      chroma: img.JpegChroma.yuv420,
    );
    TargetCompressor.debugJpegEncodeCount = 0;
    final out = TargetCompressor.compressToTarget(
      input,
      name: 'large-low.jpg',
      options: const CompressionOptions(
        targetBytes: 1,
        autoTarget: true,
        preset: ContentPreset.comic,
      ),
    );
    expect(out.passthrough, isFalse);
    expect(TargetCompressor.debugJpegEncodeCount, greaterThan(0));
    expect(math.max(out.width, out.height), lessThanOrEqualTo(1600));
  });

  test('自动模式：4:4:4 低质量 JPEG 不属于可复用的 4:2:0 标准图', () {
    final input = img.encodeJpg(
      _sample(),
      quality: 55,
      chroma: img.JpegChroma.yuv444,
    );
    TargetCompressor.debugJpegEncodeCount = 0;
    final out = TargetCompressor.compressToTarget(
      input,
      name: 'low-444.jpg',
      options: const CompressionOptions(
        targetBytes: 1,
        autoTarget: true,
        preset: ContentPreset.comic,
      ),
    );
    expect(out.passthrough, isFalse);
    expect(TargetCompressor.debugJpegEncodeCount, greaterThan(0));
  });
}
