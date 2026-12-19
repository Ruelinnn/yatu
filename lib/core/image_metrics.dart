/// 画质指标：PSNR 与 SSIM（纯 Dart）。
///
/// 只作自动化对比的辅助指标，不能替代人工目检：文字发虚、网点摩尔纹等问题
/// 在数值上未必明显。计算口径与 test/quality_test.dart 保持一致。
library;

import 'dart:math' as math;

import 'package:image/image.dart' as img;

(double, double, double) _rgbOnWhite(img.Image im, int x, int y) {
  final p = im.getPixel(x, y);
  if (im.numChannels == 4) {
    final af = p.a / 255.0;
    final inv = 1.0 - af;
    return (
      p.r * af + 255.0 * inv,
      p.g * af + 255.0 * inv,
      p.b * af + 255.0 * inv,
    );
  }
  return (p.r.toDouble(), p.g.toDouble(), p.b.toDouble());
}

/// 逐像素 RGB 均方误差换算的 PSNR（dB）。完全一致返回 99。
/// [alphaThreshold] > 0 时跳过 alpha 低于阈值的透明像素；其余带透明通道的像素
/// 统一按白底合成后再比较，与 [imageSsim] 口径保持一致。
double imagePsnr(img.Image a, img.Image b, {int alphaThreshold = 0}) {
  var mse = 0.0;
  var n = 0;
  for (var y = 0; y < a.height; y++) {
    for (var x = 0; x < a.width; x++) {
      if (a.numChannels == 4 && a.getPixel(x, y).a < alphaThreshold) continue;
      final (ra, ga, ba) = _rgbOnWhite(a, x, y);
      final (rb, gb, bb) = _rgbOnWhite(b, x, y);
      final dr = ra - rb;
      final dg = ga - gb;
      final db = ba - bb;
      mse += dr * dr + dg * dg + db * db;
      n += 3;
    }
  }
  if (n == 0) return 99.0;
  mse /= n;
  if (mse <= 1e-12) return 99.0;
  return 10 * math.log(255 * 255 / mse) / math.ln10;
}

/// 不重叠 8×8 分块的结构相似度（亮度通道，透明像素按白底合成）。
/// 适用于同口径下的内部 A/B 对比，绝对值不可直接对标高斯滑窗 SSIM 实现。
/// 两张图尺寸必须一致。
double imageSsim(img.Image a, img.Image b) {
  const c1 = 6.5025, c2 = 58.5225;
  final w = a.width, h = a.height;
  double luma(img.Image im, int x, int y) {
    final (r, g, bl) = _rgbOnWhite(im, x, y);
    return 0.299 * r + 0.587 * g + 0.114 * bl;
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
      final va = math.max(0.0, s2a / n - ma * ma);
      final vb = math.max(0.0, s2b / n - mb * mb);
      final cov = sab / n - ma * mb;
      total += ((2 * ma * mb + c1) * (2 * cov + c2)) /
          ((ma * ma + mb * mb + c1) * (va + vb + c2));
      blocks++;
    }
  }
  return total / blocks;
}

/// 比较原图与压缩结果：输出尺寸被缩放时，先把原图按 cubic 缩到输出尺寸再算指标。
({double psnr, double ssim}) compareImages(img.Image reference, img.Image output) {
  var ref = reference;
  if (ref.width != output.width || ref.height != output.height) {
    ref = img.copyResize(
      ref,
      width: output.width,
      height: output.height,
      interpolation: img.Interpolation.cubic,
    );
  }
  return (
    psnr: imagePsnr(ref, output, alphaThreshold: 8),
    ssim: imageSsim(ref, output),
  );
}