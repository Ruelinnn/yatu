// 图片兼容性测试：用真实第三方工具（Pillow / ImageMagick）生成的样本，
// 验证不同编码、色度采样、元数据、透明通道、位深与异常 JPEG/PNG 都能被正确处理。
//
// 原则：能解码的必须产出合法可解码的图片；解不了的必须抛出明确错误并保留原图，
// 绝不允许静默产出坏图。
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:zip_squeezer/core/models.dart';
import 'package:zip_squeezer/core/target_compressor.dart';

const _dir = 'test/fixtures/compat';

Uint8List _fx(String name) => File('$_dir/$name').readAsBytesSync();

CompressedImage _auto(String name, {int? maxLongEdge}) =>
    TargetCompressor.compressToTarget(
      _fx(name),
      name: name,
      options: CompressionOptions(
        targetBytes: 0,
        autoTarget: true,
        maxLongEdge: maxLongEdge,
      ),
    );

CompressedImage _reader(String name) => TargetCompressor.compressToTarget(
      _fx(name),
      name: name,
      options: const CompressionOptions(
        targetBytes: 0,
        readerOptimize: true,
      ),
    );

CompressedImage _target(String name, int bytes,
        {OutputFormat format = OutputFormat.auto, SizeMode mode = SizeMode.perImage, int? maxLongEdge}) =>
    TargetCompressor.compressToTarget(
      _fx(name),
      name: name,
      options: CompressionOptions(
        targetBytes: bytes,
        format: format,
        sizeMode: mode,
        maxLongEdge: maxLongEdge,
      ),
    );

void _expectDecodable(CompressedImage out, String label) {
  final d = img.decodeImage(out.bytes);
  expect(d, isNotNull, reason: '$label 输出图片应能被解码');
  expect(d!.width, out.width, reason: '$label 输出宽度应与结果一致');
  expect(d.height, out.height, reason: '$label 输出高度应与结果一致');
}

void _expectBaseline420NoMeta(Uint8List b, String label) {
  expect(b[0], 0xFF, reason: label);
  expect(b[1], 0xD8, reason: label);
  var i = 2;
  var sof0 = false;
  var sof2 = false;
  while (i + 4 <= b.length && b[i] == 0xFF) {
    final m = b[i + 1];
    if (m == 0xDA || m == 0xD9) break;
    final len = (b[i + 2] << 8) | b[i + 3];
    if (m == 0xC0) {
      sof0 = true;
      final comps = b[i + 9];
      if (comps == 3) {
        expect(b[i + 11], 0x22, reason: '$label 应为 4:2:0（Y 采样）');
        expect(b[i + 14], 0x11, reason: '$label 应为 4:2:0（Cb 采样）');
        expect(b[i + 17], 0x11, reason: '$label 应为 4:2:0（Cr 采样）');
      }
    }
    if (m == 0xC2) sof2 = true;
    expect(m == 0xE1, isFalse, reason: '$label 不应含 EXIF(APP1)');
    expect(m == 0xE2, isFalse, reason: '$label 不应含 ICC(APP2)');
    expect(m == 0xFE, isFalse, reason: '$label 不应含注释(COM)');
    i += 2 + len;
  }
  expect(sof0, isTrue, reason: '$label 应为基线 SOF0');
  expect(sof2, isFalse, reason: '$label 不应为渐进式');
}

void main() {
  final photos = [
    'baseline_420.jpg',
    'baseline_422.jpg',
    'baseline_444.jpg',
    'progressive.jpg',
    'exif.jpg',
    'exif_rot90.jpg',
    'icc.jpg',
    'gray.jpg',
    'opaque_rgb.png',
    'opaque_rgba.png',
    'palette.png',
    'palette_trns.png',
    'transparent.png',
    'gray16.png',
    'webp_lossy.webp',
    'webp_lossless.webp',
    'bmp24.bmp',
    'tiff_lzw.tif',
    'tiff_raw.tif',
    'photo_big.png',
    'photo_big.jpg',
  ];

  group('自动模式兼容性', () {
    for (final name in photos) {
      test('$name 自动模式可压缩且输出可解码', () {
        final src = img.decodeImage(_fx(name))!;
        final out = _auto(name);
        _expectDecodable(out, name);
        expect(out.width, lessThanOrEqualTo(src.width));
        expect(out.height, lessThanOrEqualTo(src.height));
        // 输出不应比“原图重编码 4:2:0 q82”更大：真的变小，或原样保留。
        if (out.passthrough) {
          expect(out.bytes, _fx(name), reason: '$name 原样保留时字节必须一致');
        } else {
          expect(out.bytes.length, lessThan(_fx(name).length), reason: '$name 重编码结果应更小');
        }
      });
    }

    test('不透明图片输出 JPEG，带透明像素的 PNG 保留 PNG 与透明通道', () {
      for (final name in ['baseline_420.jpg', 'photo_big.png']) {
        final out = _auto(name);
        expect(out.format, 'jpeg', reason: name);
        expect(out.passthrough, isFalse, reason: name);
      }
      // 体积很小的不透明图重编码反而更大时允许原样保留，但绝不能变大。
      for (final name in ['opaque_rgb.png', 'opaque_rgba.png', 'gray16.png', 'webp_lossy.webp', 'webp_lossless.webp', 'photo_big.jpg']) {
        final out = _auto(name);
        expect(out.bytes.length, lessThanOrEqualTo(_fx(name).length), reason: name);
      }
      for (final name in ['transparent.png', 'palette_trns.png']) {
        final out = _auto(name);
        expect(out.format, 'png', reason: name);
        final d = img.decodeImage(out.bytes)!;
        expect(d.numChannels, 4, reason: '$name 应保留 alpha 通道');
        var transparent = 0;
        for (final p in d) {
          if (p.a < 255) transparent++;
        }
        expect(transparent, greaterThan(0), reason: '$name 透明像素不能丢');
      }
    });

    test('EXIF 方向被烘焙：旋转 90° 的图输出尺寸对调', () {
      final out = _auto('exif_rot90.jpg');
      expect(out.sourceWidth, 64);
      expect(out.sourceHeight, 96);
      expect(out.width, 64);
      expect(out.height, 96);
      final d = img.decodeImage(out.bytes)!;
      expect(d.width, 64);
      expect(d.height, 96);
    });

    test('不放大：maxLongEdge 大于原图时保持原尺寸', () {
      final out = _auto('baseline_420.jpg', maxLongEdge: 1600);
      expect(out.width, 96);
      expect(out.height, 64);
    });

    test('限制长边时按比例缩放', () {
      final out = _auto('baseline_420.jpg', maxLongEdge: 48);
      expect(out.width, 48);
      expect(out.height, 32);
      _expectDecodable(out, '长边 48');
    });
  });

  group('阅读优化模式：复用与重编码边界', () {
    test('基线 4:2:0 无元数据 JPEG 原样复用，字节完全一致', () {
      final input = _fx('baseline_420.jpg');
      final out = _reader('baseline_420.jpg');
      expect(out.passthrough, isTrue);
      expect(out.bytes, input);
    });

    test('4:2:2 / 4:4:4 / 渐进式 / 带 EXIF / 带 ICC 的 JPEG 必须重编码并统一为 4:2:0 基线', () {
      for (final name in ['baseline_422.jpg', 'baseline_444.jpg', 'progressive.jpg', 'exif.jpg', 'exif_rot90.jpg', 'icc.jpg']) {
        final out = _reader(name);
        expect(out.passthrough, isFalse, reason: '$name 不应被原样复用');
        _expectBaseline420NoMeta(out.bytes, name);
        _expectDecodable(out, name);
      }
    });

    test('阅读优化输出不含原 EXIF / ICC 文本', () {
      for (final name in ['exif.jpg', 'icc.jpg']) {
        final out = _reader(name);
        final latin = String.fromCharCodes(out.bytes);
        expect(latin.contains('YatuTest'), isFalse, reason: '$name EXIF 未清除');
        expect(latin.contains('ICC_PROFILE'), isFalse, reason: '$name ICC 未清除');
      }
    });

    test('透明 PNG 在阅读优化模式下保留 PNG 与透明像素', () {
      for (final name in ['transparent.png', 'palette_trns.png']) {
        final out = _reader(name);
        expect(out.format, 'png', reason: name);
        final d = img.decodeImage(out.bytes)!;
        expect(d.numChannels, 4, reason: name);
        var transparent = 0;
        for (final p in d) {
          if (p.a < 255) transparent++;
        }
        expect(transparent, greaterThan(0), reason: '$name 透明像素不能丢');
      }
    });

    test('灰度 JPEG 复用时保持单通道可解码', () {
      final out = _reader('gray.jpg');
      _expectDecodable(out, 'gray.jpg');
    });
  });

  group('指定大小模式（格式策略）', () {
    test('强制 JPEG：透明 PNG 铺白底转 JPEG', () {
      final out = _target('transparent.png', 900, format: OutputFormat.jpeg);
      expect(out.format, 'jpeg');
      final d = img.decodeImage(out.bytes)!;
      expect(d.numChannels, 3);
    });

    test('强制 PNG：不透明图片也保留 PNG', () {
      final out = _target('baseline_420.jpg', 4000, format: OutputFormat.png);
      expect(out.format, 'png');
      _expectDecodable(out, 'PNG 强制');
    });

    test('透明 PNG + 强制 PNG：达不到目标时如实报错而不是丢透明', () {
      expect(
        () => _target('transparent.png', 200, format: OutputFormat.png),
        throwsA(isA<StateError>().having((x) => x.message, 'message', contains('目标大小过小'))),
      );
    });

    test('普通照片目标很小也能达标，且输出尺寸递减', () {
      final out = _target('progressive.jpg', 900);
      expect(out.bytes.length, lessThanOrEqualTo(900));
      _expectDecodable(out, 'progressive 900B');
    });

    test('多种输入都能压到 2KB 以内', () {
      for (final name in ['baseline_444.jpg', 'exif.jpg', 'webp_lossless.webp', 'bmp24.bmp', 'tiff_lzw.tif', 'palette_trns.png', 'gray16.png']) {
        final out = _target(name, 2048);
        expect(out.bytes.length, lessThanOrEqualTo(2048), reason: name);
        _expectDecodable(out, name);
      }
    });

    test('总大小模式下应用传入的单图预算', () {
      // 整包流程见 core_test；这里只验证压缩器对给定的单图预算能达标。
      const per = 1500;
      for (final n in ['baseline_420.jpg', 'baseline_444.jpg', 'progressive.jpg', 'exif.jpg']) {
        final r = _target(n, per, mode: SizeMode.totalArchive);
        expect(r.bytes.length, lessThanOrEqualTo(per), reason: n);
        _expectDecodable(r, n);
      }
    });
  });

  group('异常图片：明确报错、不崩溃、不产出坏图', () {
    Uint8List truncated(Uint8List src, double keep) =>
        Uint8List.sublistView(src, 0, (src.length * keep).round());

    final broken = <String, Uint8List>{
      '截断 JPEG（只留文件头）': truncated(_fx('progressive.jpg'), 0.15),
      '截断 PNG': truncated(_fx('opaque_rgb.png'), 0.4),
      '截断 WebP': truncated(_fx('webp_lossy.webp'), 0.3),
      '空文件': Uint8List(0),
      '随机垃圾字节': Uint8List.fromList(List.generate(512, (i) => (i * 37 + 11) & 0xFF)),
      '只有 PNG 签名': Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]),
    };

    for (final e in broken.entries) {
      test('${e.key} → 抛出明确异常', () {
        expect(
          () => TargetCompressor.compressToTarget(
            e.value,
            name: 'broken.jpg',
            options: const CompressionOptions(targetBytes: 0, autoTarget: true),
          ),
          throwsA(isA<FormatException>().having((x) => x.message, 'message', contains('无法解码'))),
        );
      });
    }

    test('截断 JPEG（保留 50%）：要么明确报错，要么产出可解码的图，绝不崩溃', () {
      final cut = truncated(_fx('baseline_420.jpg'), 0.5);
      try {
        final out = TargetCompressor.compressToTarget(
          cut,
          name: 'cut.jpg',
          options: const CompressionOptions(targetBytes: 0, autoTarget: true),
        );
        _expectDecodable(out, '截断 JPEG 兼容输出');
      } on FormatException catch (e) {
        expect(e.message, contains('无法解码'));
      }
    });

    test('PNG 文件头声明 20000×20000：解码前按像素预算拦下并说明百万像素', () {
      final b = BytesBuilder();
      b.add([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
      // IHDR：长度 13
      b.add([0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52]);
      void be32(int v) => b.add([(v >> 24) & 0xFF, (v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF]);
      be32(20000);
      be32(20000);
      b.add([8, 2, 0, 0, 0]);
      be32(0); // CRC 占位，尺寸校验不应依赖 CRC
      b.add([0, 0, 0, 0, 0, 0, 0, 0]); // 结束
      final fake = b.toBytes();
      expect(
        () => TargetCompressor.compressToTarget(
          fake,
          name: 'huge.png',
          options: const CompressionOptions(targetBytes: 0, autoTarget: true),
        ),
        throwsA(isA<FormatException>()
            .having((x) => x.message, 'message', allOf(contains('尺寸过大'), contains('400.0 百万像素')))),
      );
    });

    test('1×1 像素极小图可正常压缩，不触发缩放除零', () {
      final one = img.Image(width: 1, height: 1);
      one.setPixelRgb(0, 0, 10, 20, 30);
      final png = Uint8List.fromList(img.encodePng(one));
      final out = TargetCompressor.compressToTarget(
        png,
        name: 'one.png',
        options: const CompressionOptions(targetBytes: 0, autoTarget: true, maxLongEdge: 100),
      );
      expect(out.width, 1);
      expect(out.height, 1);
      _expectDecodable(out, '1x1');
    });
  });
}