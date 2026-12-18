import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:zip_squeezer/core/models.dart';
import 'package:zip_squeezer/core/target_compressor.dart';

/// 画质评估测试：使用可控的合成漫画/照片/透明图样本，输出体积、压缩率、PSNR、SSIM、
/// 编码耗时与内存占用。PSNR/SSIM 只作辅助，不能替代人工目检。
/// 样本刻意做成程序生成，避免引入有版权的漫画素材。

img.Image _blank(int w, int h) => img.Image(width: w, height: h);

void _fillRect(img.Image im, int x0, int y0, int x1, int y1, int r, int g, int b) {
  for (var y = y0.clamp(0, im.height - 1); y <= y1.clamp(0, im.height - 1); y++) {
    for (var x = x0.clamp(0, im.width - 1); x <= x1.clamp(0, im.width - 1); x++) {
      im.setPixelRgb(x, y, r, g, b);
    }
  }
}

void _line(img.Image im, int x0, int y0, int x1, int y1, int r, int g, int b, {int thick = 1}) {
  final dx = (x1 - x0).abs();
  final dy = (y1 - y0).abs();
  final steps = math.max(dx, dy);
  for (var i = 0; i <= steps; i++) {
    final t = steps == 0 ? 0.0 : i / steps;
    final x = (x0 + (x1 - x0) * t).round();
    final y = (y0 + (y1 - y0) * t).round();
    _fillRect(im, x, y, x + thick - 1, y + thick - 1, r, g, b);
  }
}

/// 黑白漫画：白底 + 黑色分镜框 + 速度线 + 网点。
img.Image _bwComic() {
  final im = _blank(900, 1200);
  _fillRect(im, 0, 0, 899, 1199, 250, 250, 250);
  for (var p = 0; p < 4; p++) {
    final x0 = 30 + (p % 2) * 430;
    final y0 = 30 + (p ~/ 2) * 570;
    final x1 = x0 + 390;
    final y1 = y0 + 520;
    for (var t = 0; t < 4; t++) {
      _line(im, x0, y0 + t, x1, y0 + t, 15, 15, 15);
      _line(im, x0, y1 - t, x1, y1 - t, 15, 15, 15);
      _line(im, x0 + t, y0, x0 + t, y1, 15, 15, 15);
      _line(im, x1 - t, y0, x1 - t, y1, 15, 15, 15);
    }
    // 对话气泡
    final cx = x0 + 200, cy = y0 + 110, rr = 90;
    for (var y = cy - rr; y <= cy + rr; y++) {
      for (var x = cx - rr; x <= cx + rr; x++) {
        final d = math.sqrt((x - cx) * (x - cx) + (y - cy) * (y - cy));
        if (d <= rr && d >= rr - 3) im.setPixelRgb(x, y, 10, 10, 10);
        if (d < rr - 3) im.setPixelRgb(x, y, 255, 255, 255);
      }
    }
    // 网点（细密半色调）
    for (var y = y0 + 250; y < y1 - 30; y += 6) {
      for (var x = x0 + 30; x < x1 - 30; x += 6) {
        final k = ((x - x0) / 360.0);
        final r = (1 + k * 2.3).round();
        for (var dy = -r; dy <= r; dy++) {
          for (var dx = -r; dx <= r; dx++) {
            if (dx * dx + dy * dy <= r * r) {
              final px = (x + dx).clamp(0, im.width - 1);
              final py = (y + dy).clamp(0, im.height - 1);
              im.setPixelRgb(px, py, 30, 30, 30);
            }
          }
        }
      }
    }
    // 人物轮廓与速度线
    for (var i = 0; i < 9; i++) {
      _line(im, x0 + 50 + i * 18, y0 + 350, x0 + 120 + i * 22, y1 - 40, 20, 20, 20, thick: 2);
    }
  }
  return im;
}

/// 彩色漫画：高饱和色块 + 黑色描边文字 + 渐变网点。
img.Image _colorComic() {
  final im = _blank(900, 1200);
  for (var y = 0; y < 1200; y++) {
    for (var x = 0; x < 900; x++) {
      final r = 245 - (y * 40 ~/ 1200);
      final g = 225 - (x * 30 ~/ 900);
      final b = 210 + (y * 20 ~/ 1200);
      im.setPixelRgb(x, y, r, g, b);
    }
  }
  final palettes = [
    [230, 70, 90],
    [250, 190, 60],
    [70, 170, 230],
    [130, 200, 90],
    [170, 110, 220],
  ];
  for (var p = 0; p < 5; p++) {
    final x0 = 30 + (p % 2) * 430;
    final y0 = 30 + (p ~/ 2) * 380;
    final c = palettes[p];
    _fillRect(im, x0, y0, x0 + 380, y0 + 330, c[0], c[1], c[2]);
    for (var t = 0; t < 3; t++) {
      _line(im, x0, y0 + t, x0 + 380, y0 + t, 25, 25, 25);
      _line(im, x0 + t, y0, x0 + t, y0 + 330, 25, 25, 25);
    }
    // 高光与阴影色块
    _fillRect(im, x0 + 40, y0 + 60, x0 + 170, y0 + 190, 255, 245, 230);
    _fillRect(im, x0 + 210, y0 + 180, x0 + 340, y0 + 300, 40, 50, 80);
    // 文字笔画（模拟黑字）
    for (var row = 0; row < 3; row++) {
      for (var col = 0; col < 8; col++) {
        final tx = x0 + 35 + col * 38;
        final ty = y0 + 230 + row * 32;
        _line(im, tx, ty, tx + 22, ty, 0, 0, 0, thick: 3);
        _line(im, tx + 11, ty, tx + 11, ty + 18, 0, 0, 0, thick: 3);
        _line(im, tx + 4, ty + 18, tx + 20, ty + 18, 0, 0, 0, thick: 3);
      }
    }
  }
  return im;
}

/// 大量文字页：白底上密集的黑色文字笔画 + 细边框。
img.Image _textComic() {
  final im = _blank(900, 1200);
  _fillRect(im, 0, 0, 899, 1199, 255, 255, 255);
  for (var t = 0; t < 3; t++) {
    _line(im, 20, 20 + t, 880, 20 + t, 0, 0, 0);
    _line(im, 20, 1180 - t, 880, 1180 - t, 0, 0, 0);
    _line(im, 20 + t, 20, 20 + t, 1180, 0, 0, 0);
    _line(im, 880 - t, 20, 880 - t, 1180, 0, 0, 0);
  }
  for (var row = 0; row < 34; row++) {
    for (var col = 0; col < 16; col++) {
      final x = 50 + col * 50;
      final y = 55 + row * 32;
      // 每个方块模拟一个 24x24 汉字的多笔结构
      _line(im, x, y + 4, x + 22, y + 4, 0, 0, 0, thick: 2);
      _line(im, x + 10, y, x + 10, y + 24, 0, 0, 0, thick: 2);
      _line(im, x + 2, y + 12, x + 20, y + 12, 0, 0, 0, thick: 2);
      _line(im, x + 4, y + 8, x, y + 22, 0, 0, 0, thick: 2);
      _line(im, x + 18, y + 8, x + 22, y + 22, 0, 0, 0, thick: 2);
      if (col % 5 == 4) _fillRect(im, x + 24, y + 18, x + 30, y + 24, 0, 0, 0);
    }
  }
  return im;
}

/// 细线与密集网点：1px 细线网 + 小半径网点 + 斜线。
img.Image _denseLines() {
  final im = _blank(900, 1200);
  _fillRect(im, 0, 0, 899, 1199, 255, 255, 255);
  for (var i = 0; i < 200; i++) {
    _line(im, 10, 10 + i * 6, 890, 10 + i * 6, 15, 15, 15);
  }
  for (var i = 0; i < 120; i++) {
    _line(im, 30 + i * 7, 20, 25 + i * 7, 1180, 40, 40, 40);
  }
  for (var y = 40; y < 1160; y += 5) {
    for (var x = 40; x < 860; x += 5) {
      final r = ((x + y) % 20 < 10) ? 1 : 2;
      for (var dy = -r; dy <= r; dy++) {
        for (var dx = -r; dx <= r; dx++) {
          if (dx * dx + dy * dy <= r * r) {
            im.setPixelRgb((x + dx).clamp(0, 899), (y + dy).clamp(0, 1199), 0, 0, 0);
          }
        }
      }
    }
  }
  return im;
}

/// 普通照片：渐变 + 低频纹理 + 少量噪点。
img.Image _photo() {
  final im = _blank(1200, 900);
  final rnd = math.Random(7);
  for (var y = 0; y < 900; y++) {
    for (var x = 0; x < 1200; x++) {
      final n = rnd.nextInt(17) - 8;
      final r = (120 + 70 * math.sin(x / 140) + 40 * math.cos(y / 90) + n).round().clamp(0, 255);
      final g = (130 + 60 * math.sin((x + y) / 170) + n).round().clamp(0, 255);
      final b = (150 + 50 * math.cos(x / 200 + y / 130) + n).round().clamp(0, 255);
      im.setPixelRgb(x, y, r, g, b);
    }
  }
  return im;
}

/// 透明背景图片：圆形与矩形，带半透明边缘。
img.Image _transparent() {
  final im = img.Image(width: 600, height: 600, numChannels: 4);
  for (var y = 0; y < 600; y++) {
    for (var x = 0; x < 600; x++) {
      im.setPixelRgba(x, y, 0, 0, 0, 0);
    }
  }
  for (var y = 0; y < 600; y++) {
    for (var x = 0; x < 600; x++) {
      final d1 = math.sqrt((x - 210) * (x - 210) + (y - 220) * (y - 220));
      final d2 = math.sqrt((x - 390) * (x - 390) + (y - 360) * (y - 360));
      if (d1 < 130 || d2 < 110) {
        final a = d2 < 110 ? 255 : ((130 - d1) / 8).clamp(0, 255).round();
        im.setPixelRgba(x, y, (200 + x / 6).round().clamp(0, 255), 80, (220 - y / 5).round().clamp(0, 255), a);
      }
    }
  }
  return im;
}

double _psnr(img.Image a, img.Image b, {int alphaThreshold = 0}) {
  var mse = 0.0;
  var n = 0;
  for (var y = 0; y < a.height; y++) {
    for (var x = 0; x < a.width; x++) {
      final pa = a.getPixel(x, y);
      final pb = b.getPixel(x, y);
      if (a.numChannels == 4 && pa.a < alphaThreshold) continue;
      final dr = pa.r - pb.r;
      final dg = pa.g - pb.g;
      final db = pa.b - pb.b;
      mse += dr * dr + dg * dg + db * db;
      n += 3;
    }
  }
  if (n == 0) return 99.0;
  mse /= n;
  if (mse <= 1e-12) return 99.0;
  return 10 * math.log(255 * 255 / mse) / math.ln10;
}

double _ssim(img.Image a, img.Image b) {
  const c1 = 6.5025, c2 = 58.5225;
  final w = a.width, h = a.height;
  double luma(img.Image im, int x, int y) {
    final p = im.getPixel(x, y);
    if (im.numChannels == 4) {
      // 透明区域统一按白底合成，保证两侧比较口径一致
      final af = p.a / 255.0;
      final r = p.r * af + 255 * (1 - af);
      final g = p.g * af + 255 * (1 - af);
      final bl = p.b * af + 255 * (1 - af);
      return 0.299 * r + 0.587 * g + 0.114 * bl;
    }
    return 0.299 * p.r + 0.587 * p.g + 0.114 * p.b;
  }

  var total = 0.0;
  var blocks = 0;
  const block = 8;
  for (var by = 0; by < h; by += block) {
    for (var bx = 0; bx < w; bx += block) {
      final x1 = math.min(bx + block, w);
      final y1 = math.min(by + block, h);
      var sa = 0.0, sb = 0.0, s2a = 0.0, s2b = 0.0, sab = 0.0;
      final n = (x1 - bx) * (y1 - by);
      for (var y = by; y < y1; y++) {
        for (var x = bx; x < x1; x++) {
          final va = luma(a, x, y);
          final vb = luma(b, x, y);
          sa += va;
          sb += vb;
          s2a += va * va;
          s2b += vb * vb;
          sab += va * vb;
        }
      }
      final ma = sa / n, mb = sb / n;
      final va = s2a / n - ma * ma;
      final vb = s2b / n - mb * mb;
      final cov = sab / n - ma * mb;
      total += ((2 * ma * mb + c1) * (2 * cov + c2)) /
          ((ma * ma + mb * mb + c1) * (va + vb + c2));
      blocks++;
    }
  }
  return total / blocks;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final samples = <String, Map<String, Object>>{
    '黑白漫画': {'img': _bwComic(), 'preset': ContentPreset.comic, 'jpeg': true},
    '彩色漫画': {'img': _colorComic(), 'preset': ContentPreset.comic, 'jpeg': true},
    '大量文字': {'img': _textComic(), 'preset': ContentPreset.comic, 'jpeg': true},
    '细线网点': {'img': _denseLines(), 'preset': ContentPreset.comic, 'jpeg': true},
    '普通照片': {'img': _photo(), 'preset': ContentPreset.photo, 'jpeg': true},
    '透明图片': {'img': _transparent(), 'preset': ContentPreset.general, 'jpeg': false},
  };

  test('合成漫画/照片/透明图压缩质量评估', () {
    final dir = Directory.systemTemp.createTempSync('yatu_quality_');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });
    // 表头：样本 | 原体积KB | 压缩后KB | 压缩率 | 尺寸 | PSNR | SSIM | 编码ms | RSS增量MB | 输出格式
    // ignore: avoid_print
    print('QUALITY_HEADER|样本|原KB|后KB|压缩率|尺寸|PSNR|SSIM|编码ms|RSS增量MB|格式');
    for (final entry in samples.entries) {
      final name = entry.key;
      final im = entry.value['img'] as img.Image;
      final preset = entry.value['preset'] as ContentPreset;
      final isJpeg = entry.value['jpeg'] as bool;
      final original = isJpeg
          ? img.encodeJpg(im, quality: 95)
          : img.encodePng(im);
      final origFile = File('${dir.path}/$name-original.${isJpeg ? 'jpg' : 'png'}')
        ..writeAsBytesSync(original);

      final rssBefore = ProcessInfo.currentRss;
      final sw = Stopwatch()..start();
      final out = TargetCompressor.compressToTarget(
        original,
        name: origFile.path.split('/').last,
        options: CompressionOptions(
          targetBytes: 1,
          autoTarget: true,
          preset: preset,
        ),
      );
      sw.stop();
      final rssDeltaMb = (ProcessInfo.currentRss - rssBefore) / (1024 * 1024);
      File('${dir.path}/$name-compressed.${out.format == 'png' ? 'png' : 'jpg'}')
          .writeAsBytesSync(out.bytes);

      final decoded = img.decodeImage(out.bytes)!;
      expect(decoded.width, out.width);
      expect(decoded.height, out.height);
      expect(out.bytes.length, lessThanOrEqualTo(original.length),
          reason: '$name 压缩后体积不应超过原图');

      final double psnr;
      final double ssim;
      if (!isJpeg) {
        // 透明图：忽略完全透明像素的颜色，单独检查透明通道没有丢失
        psnr = _psnr(im, decoded, alphaThreshold: 8);
        ssim = _ssim(im, decoded);
        var transparent = 0;
        var kept = 0;
        for (var y = 0; y < im.height; y += 7) {
          for (var x = 0; x < im.width; x += 7) {
            if (im.getPixel(x, y).a == 0) {
              transparent++;
              if (decoded.getPixel(x, y).a == 0) kept++;
            }
          }
        }
        expect(transparent, greaterThan(0));
        expect(kept / transparent, greaterThan(0.98), reason: '透明区域应保持透明');
      } else {
        psnr = _psnr(im, decoded);
        ssim = _ssim(im, decoded);
      }

      final ratio = (1 - out.bytes.length / original.length) * 100;
      // ignore: avoid_print
      print('QUALITY_ROW|$name|${(original.length / 1024).toStringAsFixed(1)}|'
          '${(out.bytes.length / 1024).toStringAsFixed(1)}|${ratio.toStringAsFixed(1)}%|'
          '${decoded.width}x${decoded.height}|${psnr.toStringAsFixed(2)}|'
          '${ssim.toStringAsFixed(4)}|${sw.elapsedMilliseconds}|'
          '${rssDeltaMb.toStringAsFixed(1)}|${out.format}');

      // 辅助阈值：只用于发现灾难性画质倒退，不替代人工目检。
      expect(psnr, greaterThan(isJpeg ? 27.0 : 30.0), reason: '$name PSNR 过低');
      expect(ssim, greaterThan(0.80), reason: '$name SSIM 过低');
    }
  });
}
