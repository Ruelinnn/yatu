import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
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
  });
}
