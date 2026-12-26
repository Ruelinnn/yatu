import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:zip_squeezer/core/image_metrics.dart';
import 'package:zip_squeezer/core/models.dart';
import 'package:zip_squeezer/core/target_compressor.dart';

img.Image _semiTransparent() {
  final im = img.Image(width: 8, height: 8, numChannels: 4);
  for (var y = 0; y < 8; y++) {
    for (var x = 0; x < 8; x++) {
      im.setPixelRgba(x, y, 255, 0, 0, 128);
    }
  }
  return im;
}

img.Image _opaque(int r, int g, int b) {
  final im = img.Image(width: 8, height: 8);
  for (var y = 0; y < 8; y++) {
    for (var x = 0; x < 8; x++) {
      im.setPixelRgb(x, y, r, g, b);
    }
  }
  return im;
}

void main() {
  test('PSNR 对半透明像素先按白底合成，与 SSIM 口径一致', () {
    final rgba = _semiTransparent();
    // 红 50% 透明叠在白底上 ≈ (255, 127, 127)。
    final psnr = imagePsnr(rgba, _opaque(255, 127, 127));
    final ssim = imageSsim(rgba, _opaque(255, 127, 127));
    expect(psnr, greaterThan(60));
    expect(ssim, greaterThan(0.999));
    // 与不透明纯红对比应明显变差（旧口径只比原始 RGB 会得到 99）。
    expect(imagePsnr(rgba, _opaque(255, 0, 0)), lessThan(30));
  });

  test('PNG 头宽高极大时按尺寸过大拒绝，而不是整数溢出后放行', () {
    final header = Uint8List(24);
    header.setAll(0, [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
    header.fillRange(16, 24, 0xFF); // 宽高均为 0xFFFFFFFF
    expect(
      () => TargetCompressor.compressToTarget(
        header,
        name: 'huge.png',
        options: const CompressionOptions(
          targetBytes: 1024,
          autoTarget: true,
          preset: ContentPreset.comic,
        ),
      ),
      throwsA(isA<FormatException>().having(
        (e) => e.message,
        'message',
        contains('图片尺寸过大'),
      )),
    );
  });

  test('JPEG 字节被误命名为 .png 时，原样复用的格式标记应为 jpeg', () {
    final jpeg = img.encodeJpg(
      _opaque(120, 130, 140),
      quality: 50,
      chroma: img.JpegChroma.yuv420,
    );
    final autoOut = TargetCompressor.compressToTarget(
      jpeg,
      name: 'mislabeled.png',
      options: const CompressionOptions(
        targetBytes: 1,
        autoTarget: true,
        preset: ContentPreset.comic,
      ),
    );
    expect(autoOut.passthrough, isTrue);
    expect(autoOut.format, 'jpeg');

    final readerOut = TargetCompressor.compressToTarget(
      jpeg,
      name: 'mislabeled.png',
      options: const CompressionOptions(
        targetBytes: 1,
        readerOptimize: true,
      ),
    );
    expect(readerOut.passthrough, isTrue);
    expect(readerOut.format, 'jpeg');

    final targetOut = TargetCompressor.compressToTarget(
      jpeg,
      name: 'mislabeled.png',
      options: CompressionOptions(targetBytes: jpeg.length + 1024),
    );
    expect(targetOut.passthrough, isTrue);
    expect(targetOut.format, 'jpeg');
  });

  test('指定大小模式：输入已经是目标格式且未超目标时原样直通，不做无意义重编码', () {
    final png = img.encodePng(_opaque(30, 90, 160));
    final pngOut = TargetCompressor.compressToTarget(
      png,
      name: 'already.png',
      options: CompressionOptions(
        targetBytes: png.length + 1024,
        format: OutputFormat.png,
      ),
    );
    expect(pngOut.passthrough, isTrue);
    expect(identical(pngOut.bytes, png), isTrue);
    expect(pngOut.format, 'png');

    final jpeg = img.encodeJpg(_opaque(30, 90, 160), quality: 85);
    final jpgOut = TargetCompressor.compressToTarget(
      jpeg,
      name: 'already.jpg',
      options: CompressionOptions(
        targetBytes: jpeg.length + 1024,
        format: OutputFormat.jpeg,
      ),
    );
    expect(jpgOut.passthrough, isTrue);
    expect(identical(jpgOut.bytes, jpeg), isTrue);
    expect(jpgOut.format, anyOf('jpg', 'jpeg'));

    // 但强制 PNG 时 JPEG 输入必须真正转码，不能直通。
    final converted = TargetCompressor.compressToTarget(
      jpeg,
      name: 'photo.jpg',
      options: CompressionOptions(
        targetBytes: jpeg.length + 4096,
        format: OutputFormat.png,
      ),
    );
    expect(converted.passthrough, isFalse);
    expect(converted.format, 'png');
    expect(converted.bytes.take(4), [0x89, 0x50, 0x4E, 0x47]);
  });

  test('PNG 字节被误命名为 .jpg 时，原样复用的格式标记应为 png', () {
    final png = img.encodePng(_opaque(10, 20, 30));
    final out = TargetCompressor.compressToTarget(
      png,
      name: 'mislabeled.jpg',
      options: CompressionOptions(targetBytes: png.length + 1024),
    );
    expect(out.passthrough, isTrue);
    expect(out.format, 'png');
  });
}
