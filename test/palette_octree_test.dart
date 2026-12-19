import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:zip_squeezer/core/image_metrics.dart';
import 'package:zip_squeezer/core/models.dart';
import 'package:zip_squeezer/core/target_compressor.dart';

void main() {
  test('指定体积 PNG：调色板量化后仍满足目标体积且不缩尺寸', () {
    final im = img.Image(width: 600, height: 800);
    for (var y = 0; y < 800; y++) {
      for (var x = 0; x < 600; x++) {
        im.setPixelRgb(
          x,
          y,
          (40 + 180 * x / 600).round(),
          (60 + 150 * y / 800).round(),
          (200 - 120 * x / 600).round(),
        );
      }
    }
    for (var y = 80; y < 720; y += 36) {
      for (var x = 40; x < 560; x += 36) {
        for (var dy = 0; dy < 4; dy++) {
          for (var dx = 0; dx < 22; dx++) {
            im.setPixelRgb(x + dx, y + dy, 0, 0, 0);
          }
        }
      }
    }
    final original = img.encodePng(im);
    const target = 5200;
    expect(original.length, greaterThan(target));
    final out = TargetCompressor.compressToTarget(
      original,
      name: 'gradient.png',
      options: const CompressionOptions(
        targetBytes: target,
        format: OutputFormat.png,
        preset: ContentPreset.comic,
      ),
    );
    expect(out.bytes.length, lessThanOrEqualTo(target));
    expect(out.width, 600);
    expect(out.height, 800);

    // 减色后的画质下限：不能只顾体积把线稿和网点糊掉。
    final decoded = img.decodePng(out.bytes);
    expect(decoded, isNotNull);
    final quality = compareImages(im, decoded!);
    expect(quality.psnr, greaterThan(25));
    expect(quality.ssim, greaterThan(0.90));
  });

  test('同一张图 octree 与 neuralNet 调色板量化的体积/画质对比', () {
    final im = img.Image(width: 600, height: 800);
    for (var y = 0; y < 800; y++) {
      for (var x = 0; x < 600; x++) {
        im.setPixelRgb(
          x,
          y,
          (40 + 180 * x / 600).round(),
          (60 + 150 * y / 800).round(),
          (200 - 120 * x / 600).round(),
        );
      }
    }
    for (var y = 80; y < 720; y += 36) {
      for (var x = 40; x < 560; x += 36) {
        for (var dy = 0; dy < 4; dy++) {
          for (var dx = 0; dx < 22; dx++) {
            im.setPixelRgb(x + dx, y + dy, 0, 0, 0);
          }
        }
      }
    }
    final original = img.encodePng(im);
    const target = 5200;
    const options = CompressionOptions(
      targetBytes: target,
      format: OutputFormat.png,
      preset: ContentPreset.comic,
    );
    final octree = TargetCompressor.compressToTarget(
      original,
      name: 'gradient.png',
      options: options,
      paletteQuantizer: img.QuantizeMethod.octree,
    );
    final neural = TargetCompressor.compressToTarget(
      original,
      name: 'gradient.png',
      options: options,
      paletteQuantizer: img.QuantizeMethod.neuralNet,
    );
    expect(octree.bytes.length, lessThanOrEqualTo(target));
    expect(neural.bytes.length, lessThanOrEqualTo(target));
    final octQ = compareImages(im, img.decodePng(octree.bytes)!);
    final nnQ = compareImages(im, img.decodePng(neural.bytes)!);
    // 两者都必须达到最低画质要求；octree 的画质不应明显落后于 neuralNet。
    expect(octQ.psnr, greaterThan(25));
    expect(octQ.ssim, greaterThan(0.90));
    expect(nnQ.psnr, greaterThan(25));
    expect(nnQ.ssim, greaterThan(0.90));
    expect(octQ.ssim, greaterThanOrEqualTo(nnQ.ssim - 0.02));
  });
}
