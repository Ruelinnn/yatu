import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:zip_squeezer/core/archive_processor.dart';
import 'package:zip_squeezer/core/formats.dart';
import 'package:zip_squeezer/core/models.dart';
import 'package:zip_squeezer/core/preview_sampler.dart';
import 'package:zip_squeezer/core/target_compressor.dart';
import 'package:zip_squeezer/core/zip_io.dart';

/// 生成一张“照片质感”的图：平滑渐变打底 + 少量噪点 + 一些细节。
/// JPEG 压得动（质量可以往下调），但 q95 时体积仍远大于测试目标。
Uint8List makeNoisyJpeg(int width, int height, {int quality = 95}) {
  final rnd = math.Random(42);
  final image = img.Image(width: width, height: height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final base =
          128 +
          (math.sin(x / 23.0) * 45).round() +
          (math.cos(y / 17.0) * 45).round() +
          (math.sin((x + y) / 41.0) * 25).round();
      int channel(int seed) {
        final noise = rnd.nextInt(41) - 20;
        return (base + noise + seed * 12).clamp(0, 255);
      }

      image.setPixelRgb(x, y, channel(0), channel(1), channel(2));
    }
  }
  // 默认按标准 4:2:0 色度采样编码（与常见相机/漫画包一致）。
  return img.encodeJpg(image, quality: quality, chroma: img.JpegChroma.yuv420);
}

Uint8List makeTransparentPng(int width, int height) {
  final rnd = math.Random(7);
  final image = img.Image(width: width, height: height, numChannels: 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final alpha = (x + y) % 5 == 0 ? 0 : 255;
      image.setPixelRgba(
        x,
        y,
        rnd.nextInt(256),
        rnd.nextInt(256),
        rnd.nextInt(256),
        alpha,
      );
    }
  }
  return img.encodePng(image);
}

void main() {
  group('TargetCompressor', () {
    test('大 JPEG 压到目标大小以内，并尽量贴着上限', () {
      final input = makeNoisyJpeg(800, 600);
      final target = 120 * 1024;
      expect(input.length, greaterThan(target));

      final out = TargetCompressor.compressToTarget(
        input,
        name: 'a.jpg',
        options: CompressionOptions(targetBytes: target),
      );

      expect(out.passthrough, isFalse);
      expect(out.format, 'jpeg');
      expect(out.bytes.length, lessThanOrEqualTo(target));
      // 二分查找应贴着目标，至少用掉 85% 的预算。
      expect(out.bytes.length, greaterThan(target * 0.85));
      expect(out.quality, inInclusiveRange(40, 95));
      expect(out.width, 800);
      expect(out.height, 600);

      final decoded = img.decodeJpg(out.bytes);
      expect(decoded, isNotNull);
      expect(decoded!.width, 800);
      expect(decoded.height, 600);
    });

    test('原图已达标且为自动格式时原样保留', () {
      final input = makeNoisyJpeg(200, 150);
      final out = TargetCompressor.compressToTarget(
        input,
        name: 'small.jpg',
        options: CompressionOptions(targetBytes: 50 * 1024 * 1024),
      );
      expect(out.passthrough, isTrue);
      expect(out.bytes.length, input.length);
      expect(out.format, 'jpg');
    });

    test('质量探底仍超标时自动缩小尺寸', () {
      final input = makeNoisyJpeg(1600, 1200);
      final target = 60 * 1024;

      final out = TargetCompressor.compressToTarget(
        input,
        name: 'big.jpg',
        options: CompressionOptions(targetBytes: target),
      );

      expect(out.bytes.length, lessThanOrEqualTo(target));
      expect(out.width, lessThan(1600));
      expect(out.height, lessThan(1200));
      // 宽高比保持不变
      expect((out.width / out.height - 1600 / 1200).abs(), lessThan(0.01));
    });

    test('maxLongEdge 限制长边', () {
      final input = makeNoisyJpeg(800, 600);
      final out = TargetCompressor.compressToTarget(
        input,
        name: 'a.jpg',
        options: CompressionOptions(
          targetBytes: 10 * 1024 * 1024,
          maxLongEdge: 400,
        ),
      );
      expect(out.width, 400);
      expect(out.height, 300);
      expect(out.passthrough, isFalse);
    });

    test('带透明像素的图自动保留 PNG，并靠缩尺寸达标', () {
      final input = makeTransparentPng(400, 300);
      final target = (input.length * 0.5).round();

      final out = TargetCompressor.compressToTarget(
        input,
        name: 'logo.png',
        options: CompressionOptions(targetBytes: target),
      );

      expect(out.format, 'png');
      expect(out.bytes.length, lessThanOrEqualTo(target));
      expect(out.width, lessThan(400));
    });

    test('不透明 PNG 自动模式转成 JPEG', () {
      final opaquePng = img.encodePng(img.decodeJpg(makeNoisyJpeg(300, 200))!);
      final out = TargetCompressor.compressToTarget(
        opaquePng,
        name: 'photo.png',
        options: CompressionOptions(targetBytes: 80 * 1024),
      );
      expect(out.format, 'jpeg');
      expect(out.bytes.length, lessThanOrEqualTo(80 * 1024));
    });

    test('强制 JPEG 时透明图铺白底输出 JPEG', () {
      final input = makeTransparentPng(100, 80);
      final out = TargetCompressor.compressToTarget(
        input,
        name: 'logo.png',
        options: CompressionOptions(
          targetBytes: 50 * 1024,
          format: OutputFormat.jpeg,
        ),
      );
      expect(out.format, 'jpeg');
      final decoded = img.decodeJpg(out.bytes)!;
      // 左上角 (0,0) 在原图里是透明像素，铺白底后应接近白色
      // （4:2:0 色度采样会把相邻像素的彩色轻微混进来，所以留一点余量）。
      final p = decoded.getPixel(0, 0);
      expect(p.r, greaterThan(230));
      expect(p.g, greaterThan(230));
      expect(p.b, greaterThan(230));
    });

    test('自动模式：长边压到 1600、质量 82，一次成型', () {
      final input = makeNoisyJpeg(2000, 1500);
      final out = TargetCompressor.compressToTarget(
        input,
        name: 'big.jpg',
        options: const CompressionOptions(targetBytes: 1, autoTarget: true),
      );
      expect(out.passthrough, isFalse);
      expect(out.format, 'jpeg');
      expect(out.width, 1600);
      expect(out.height, 1200);
      expect(out.quality, kAutoQuality);
      expect(out.bytes.length, lessThan(input.length));
      expect(img.decodeJpg(out.bytes), isNotNull);
    });

    test('自动模式：小于 1MB 但压得松的旧 JPEG 也会重新压到 1600 / 82', () {
      // 640x480 不到 1MB，但用 q100 存得很松——以前会被“小于 1MB 就跳过”，压完几乎没变小。
      final input = makeNoisyJpeg(640, 480, quality: 100);
      expect(input.length, lessThan(1024 * 1024));
      final out = TargetCompressor.compressToTarget(
        input,
        name: 'old.jpg',
        options: const CompressionOptions(targetBytes: 1, autoTarget: true),
      );
      expect(out.passthrough, isFalse);
      expect(out.format, 'jpeg');
      expect(out.quality, kAutoQuality);
      expect(out.bytes.length, lessThan(input.length));
      expect(img.decodeJpg(out.bytes), isNotNull);
    });

    test('自动模式：重编码反而更大时保留原图，绝不越压越大', () {
      // 尺寸没超标、本身已经压得很狠（q35）的 JPEG，重编码成 q82 会更大 → 原样保留。
      final input = makeNoisyJpeg(400, 300, quality: 35);
      final out = TargetCompressor.compressToTarget(
        input,
        name: 'small.jpg',
        options: const CompressionOptions(targetBytes: 1, autoTarget: true),
      );
      expect(out.passthrough, isTrue);
      expect(identical(out.bytes, input), isTrue);
    });

    test('自动模式：不透明小 PNG 转 JPEG 后反而更大时保留原 PNG', () {
      // 纯色块 PNG 体积很小，转成 JPEG 不会更小。
      final flat = img.Image(width: 120, height: 90);
      img.fill(flat, color: img.ColorRgb8(240, 240, 240));
      final png = img.encodePng(flat);
      final out = TargetCompressor.compressToTarget(
        png,
        name: 'flat.png',
        options: const CompressionOptions(targetBytes: 1, autoTarget: true),
      );
      expect(out.passthrough, isTrue);
      expect(identical(out.bytes, png), isTrue);
    });

    test('16 位带透明 PNG 铺白底不溢出（输出仍是正常 JPEG）', () {
      final src = img.Image(
        width: 40,
        height: 30,
        format: img.Format.uint16,
        numChannels: 4,
      );
      for (var y = 0; y < 30; y++) {
        for (var x = 0; x < 40; x++) {
          src.setPixelRgba(x, y, 65535, 0, 0, x < 20 ? 0 : 65535);
        }
      }
      final png = img.encodePng(src);
      final out = TargetCompressor.compressToTarget(
        png,
        name: 'deep.png',
        options: const CompressionOptions(
          targetBytes: 500 * 1024,
          format: OutputFormat.jpeg,
        ),
      );
      final decoded = img.decodeJpg(out.bytes)!;
      // 左半边全透明 → 铺白后接近白色；右半边是纯红。
      final left = decoded.getPixel(5, 15); // 左半边全透明 → 应铺成白色
      final right = decoded.getPixel(32, 15); // 右半边不透明纯红
      expect(left.r, greaterThan(235));
      expect(left.g, greaterThan(235));
      expect(left.b, greaterThan(235));
      expect(right.r, greaterThan(200));
      expect(right.g, lessThan(60));
      expect(right.b, lessThan(60));
    });

    test('自动模式：不透明 PNG 转成 JPEG，扩展名逻辑由处理器负责', () {
      final png = img.encodePng(img.decodeJpg(makeNoisyJpeg(500, 400))!);
      final out = TargetCompressor.compressToTarget(
        png,
        name: 'shot.png',
        options: const CompressionOptions(targetBytes: 1, autoTarget: true),
      );
      expect(out.format, 'jpeg');
      expect(out.quality, kAutoQuality);
      expect(out.bytes.length, lessThan(png.length));
    });

    test('阅读优化：大图缩到 1600 并输出基线 JPEG', () {
      final input = makeNoisyJpeg(2000, 1500);
      final out = TargetCompressor.compressToTarget(
        input,
        name: 'old.jpg',
        options: const CompressionOptions(targetBytes: 1, readerOptimize: true),
      );
      expect(out.passthrough, isFalse);
      expect(out.format, 'jpeg');
      expect(out.width, 1600);
      expect(out.height, 1200);
      expect(out.quality, kReaderQuality);
      expect(img.decodeJpg(out.bytes), isNotNull);
    });

    test('阅读优化：尺寸不超标的基线 JPEG 原样保留', () {
      final input = makeNoisyJpeg(800, 600);
      final out = TargetCompressor.compressToTarget(
        input,
        name: 'ok.jpg',
        options: const CompressionOptions(targetBytes: 1, readerOptimize: true),
      );
      expect(out.passthrough, isTrue);
      expect(identical(out.bytes, input), isTrue);
    });

    test('阅读优化：不透明 PNG 转成基线 JPEG 并清除元数据', () {
      final opaque = img.Image(width: 500, height: 400);
      for (var y = 0; y < 400; y++) {
        for (var x = 0; x < 500; x++) {
          opaque.setPixelRgb(x, y, (x * 3) % 256, (y * 5) % 256, (x + y) % 256);
        }
      }
      final out = TargetCompressor.compressToTarget(
        Uint8List.fromList(img.encodePng(opaque)),
        name: 'page.png',
        options: const CompressionOptions(targetBytes: 1, readerOptimize: true),
      );
      expect(out.passthrough, isFalse);
      expect(out.format, 'jpeg');
      expect(out.quality, kReaderQuality);
      expect(img.decodeJpg(out.bytes), isNotNull);
    });

    test('阅读优化：透明 PNG 保留 PNG 与透明通道，不铺白底', () {
      final input = makeTransparentPng(500, 400);
      final out = TargetCompressor.compressToTarget(
        input,
        name: 'page.png',
        options: const CompressionOptions(targetBytes: 1, readerOptimize: true),
      );
      expect(out.passthrough, isFalse);
      expect(out.format, 'png');
      expect(out.quality, isNull);
      final d = img.decodePng(out.bytes)!;
      var transparent = 0;
      for (final p in d) {
        if (p.a == 0) transparent++;
      }
      expect(transparent, greaterThan(0), reason: '透明像素不能丢');
    });

    test('坏数据抛出 FormatException', () {
      expect(
        () => TargetCompressor.compressToTarget(
          Uint8List.fromList([1, 2, 3, 4, 5]),
          name: 'bad.jpg',
          options: const CompressionOptions(targetBytes: 1024),
        ),
        throwsFormatException,
      );
    });

    test('带大段 APP1/EXIF 的 JPEG 直接走 JPEG 解码器也能正常压缩', () {
      final body = makeNoisyJpeg(640, 480, quality: 90);
      const payloadLen = 12000;
      final app1Len = payloadLen + 2;
      final b = BytesBuilder();
      b.add([0xFF, 0xD8, 0xFF, 0xE1, app1Len >> 8, app1Len & 0xFF]);
      b.add('Exif\u0000\u0000'.codeUnits);
      b.add(Uint8List(payloadLen));
      b.add(body.sublist(2)); // 跳过原 SOI
      final withBigExif = b.toBytes();
      final out = TargetCompressor.compressToTarget(
        withBigExif,
        name: 'large_exif.jpg',
        options: const CompressionOptions(
          targetBytes: 1024 * 1024,
          autoTarget: true,
          preset: ContentPreset.photo,
        ),
      );
      expect(out.format, 'jpeg');
      expect(out.passthrough, isFalse);
      expect(out.width, greaterThan(0));
    });
  });

  group('formats', () {
    test('formatBytes', () {
      expect(formatBytes(512), '512 B');
      expect(formatBytes(2048), '2.0 KB');
      expect(formatBytes(5 * 1024 * 1024), '5.0 MB');
      expect(formatBytes(12 * 1024 * 1024 + 400 * 1024), '12.4 MB');
    });

    test('isCompressibleImageName 跳过资源文件与 gif', () {
      expect(isCompressibleImageName('a/b/001.jpg'), isTrue);
      expect(isCompressibleImageName('a/002.PNG'), isTrue);
      expect(isCompressibleImageName('__MACOSX/a/._001.jpg'), isFalse);
      expect(isCompressibleImageName('a/._001.jpg'), isFalse);
      expect(isCompressibleImageName('a/anim.gif'), isFalse);
      expect(isCompressibleImageName('info.txt'), isFalse);
    });

    test('parseTargetBytes', () {
      expect(parseTargetBytes('5', mega: true), 5 * 1024 * 1024);
      expect(parseTargetBytes('1.5', mega: true), (1.5 * 1024 * 1024).round());
      expect(parseTargetBytes('800', mega: false), 800 * 1024);
      expect(parseTargetBytes('abc', mega: true), isNull);
      expect(parseTargetBytes('-1', mega: true), isNull);
      expect(parseTargetBytes('0', mega: true), isNull);
    });
  });

  group('processArchive', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('zip_squeezer_test_');
    });

    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    String writeTestArchive() {
      final archive = Archive();
      final img1 = makeNoisyJpeg(800, 600);
      final img2 = makeNoisyJpeg(640, 480);
      final img3 = makeNoisyJpeg(120, 90); // 小图，应原样保留
      archive.add(ArchiveFile.bytes('comic/001.jpg', img1));
      archive.add(ArchiveFile.bytes('comic/002.jpg', img2));
      archive.add(ArchiveFile.bytes('comic/003.jpg', img3));
      archive.add(ArchiveFile.string('info.txt', 'hello comic'));
      archive.add(ArchiveFile.directory('empty/'));
      final path = '${tempDir.path}/sample.cbz';
      File(path).writeAsBytesSync(
        ZipEncoder().encodeBytes(archive, level: DeflateLevel.bestCompression),
      );
      return path;
    }

    test('scanArchive 统计图片与其它文件', () {
      final path = writeTestArchive();
      final summary = scanArchive(path);
      expect(summary.imageCount, 3);
      expect(summary.otherFileCount, 1);
      expect(summary.fileSize, File(path).lengthSync());
      expect(summary.totalImageBytes, greaterThan(0));
    });

    test('每张图片模式：逐张达标、其它文件与目录保留', () async {
      final source = writeTestArchive();
      final output = '${tempDir.path}/out/sample_compressed.cbz';
      final progress = <TaskProgress>[];

      final result = await processArchive(
        ArchiveJob(
          sourcePath: source,
          outputPath: output,
          options: const CompressionOptions(targetBytes: 100 * 1024),
        ),
        onProgress: progress.add,
        cancel: CancelFlag(),
      );

      expect(result.images.length, 3);
      expect(result.failedCount, 0);
      expect(result.compressedCount, 2);
      expect(result.skippedCount, 1);
      expect(result.keptFileCount, 1);
      expect(result.outputSize, File(output).lengthSync());
      expect(result.outputSize, lessThan(result.originalSize));
      expect(progress.last.fraction, 1.0);
      expect(progress.last.stage, '完成');

      // 输出压缩包里的每张图都应 ≤ 目标（未压缩的小图除外）。
      final outArchive = ZipDecoder().decodeBytes(
        File(output).readAsBytesSync(),
      );
      final byName = {for (final f in outArchive.files) f.name: f};
      expect(byName.containsKey('info.txt'), isTrue);
      expect(String.fromCharCodes(byName['info.txt']!.content), 'hello comic');
      expect(byName.containsKey('empty/'), isTrue);
      for (final name in ['comic/001.jpg', 'comic/002.jpg']) {
        final bytes = byName[name]!.content;
        expect(bytes.length, lessThanOrEqualTo(100 * 1024));
        expect(img.decodeJpg(bytes), isNotNull);
      }
      // 小图原样保留：解压后字节与源条目一致，包内体积按压缩字节统计且与源一致
      expect(
        byName['comic/003.jpg']!.content,
        readArchiveEntry(source, 'comic/003.jpg'),
      );
      expect(
        result.images[2].originalBytes,
        result.images[2].compressedBytes,
      );
      expect(result.images[2].skipped, isTrue);

      // 预览用接口能按条目名取回原始字节
      final original = readArchiveEntry(source, 'comic/001.jpg');
      expect(original, isNotNull);
      expect(img.decodeJpg(original!), isNotNull);
    });

    test('整包模式：输出压缩包不超过目标大小', () async {
      final source = writeTestArchive();
      final output = '${tempDir.path}/total_compressed.cbz';
      final target = 180 * 1024;

      final result = await processArchive(
        ArchiveJob(
          sourcePath: source,
          outputPath: output,
          options: CompressionOptions(
            targetBytes: target,
            sizeMode: SizeMode.totalArchive,
          ),
        ),
        onProgress: (_) {},
        cancel: CancelFlag(),
      );

      expect(result.outputSize, lessThanOrEqualTo(target));
      expect(File(output).existsSync(), isTrue);
      expect(
        ZipDecoder().decodeBytes(File(output).readAsBytesSync()).files,
        isNotEmpty,
      );
    });

    test('不透明 PNG 转 JPEG 时，输出条目扩展名同步改成 .jpg', () async {
      final png = img.encodePng(img.decodeJpg(makeNoisyJpeg(400, 300))!);
      final archive = Archive()..add(ArchiveFile.bytes('pic/004.png', png));
      final source = '${tempDir.path}/pngpack.zip';
      File(source).writeAsBytesSync(ZipEncoder().encodeBytes(archive));
      final output = '${tempDir.path}/pngpack_out.zip';

      final result = await processArchive(
        ArchiveJob(
          sourcePath: source,
          outputPath: output,
          options: const CompressionOptions(targetBytes: 60 * 1024),
        ),
        onProgress: (_) {},
        cancel: CancelFlag(),
      );

      expect(result.images.single.outputFormat, 'jpeg');
      expect(result.images.single.outputName, 'pic/004.jpg');
      final names = ZipDecoder()
          .decodeBytes(File(output).readAsBytesSync())
          .files
          .map((f) => f.name)
          .toList();
      expect(names, ['pic/004.jpg']);
    });

    test('自动模式端到端：结果标记 autoTarget，输出包可读', () async {
      final source = writeTestArchive();
      final output = '${tempDir.path}/auto_out.cbz';
      final result = await processArchive(
        ArchiveJob(
          sourcePath: source,
          outputPath: output,
          options: const CompressionOptions(targetBytes: 1, autoTarget: true),
        ),
        onProgress: (_) {},
        cancel: CancelFlag(),
      );
      expect(result.autoTarget, isTrue);
      expect(result.failedCount, 0);
      expect(result.compressedCount + result.skippedCount, 3);
      final outArchive = ZipDecoder().decodeBytes(
        File(output).readAsBytesSync(),
      );
      expect(
        outArchive.files.map((f) => f.name).toSet(),
        containsAll([
          'comic/001.jpg',
          'comic/002.jpg',
          'comic/003.jpg',
          'info.txt',
        ]),
      );
    });

    test('取消后抛出 TaskCancelledException 且不产生输出文件', () async {
      final source = writeTestArchive();
      final output = '${tempDir.path}/cancelled.zip';
      final cancel = CancelFlag();
      cancel.cancelled = true;

      await expectLater(
        processArchive(
          ArchiveJob(
            sourcePath: source,
            outputPath: output,
            options: const CompressionOptions(targetBytes: 100 * 1024),
          ),
          onProgress: (_) {},
          cancel: cancel,
        ),
        throwsA(isA<TaskCancelledException>()),
      );
      expect(File(output).existsSync(), isFalse);
    });

    test('不是 zip 的文件给出友好错误', () {
      final fake = '${tempDir.path}/fake.zip';
      File(fake).writeAsStringSync('this is not a zip file at all');
      expect(() => scanArchive(fake), throwsA(isA<ArchiveFormatException>()));
    });

    test('没有图片的压缩包给出友好错误', () async {
      final archive = Archive()
        ..add(ArchiveFile.string('readme.txt', 'no images'));
      final path = '${tempDir.path}/noimg.zip';
      File(path).writeAsBytesSync(ZipEncoder().encodeBytes(archive));
      await expectLater(
        processArchive(
          ArchiveJob(
            sourcePath: path,
            outputPath: '${tempDir.path}/x.zip',
            options: const CompressionOptions(targetBytes: 1024 * 1024),
          ),
          onProgress: (_) {},
          cancel: CancelFlag(),
        ),
        throwsA(isA<ArchiveFormatException>()),
      );
    });
  });

  group('PreviewSampler 压缩前预览', () {
    late Directory tempDir;
    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('preview_sampler_test');
    });
    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    String writeArchive(int count) {
      final archive = Archive();
      for (var i = 0; i < count; i++) {
        // 每张尺寸略有不同，避免完全相同被当成同一张。
        archive.add(
          ArchiveFile.bytes(
            'pages/${(i + 1).toString().padLeft(3, '0')}.jpg',
            makeNoisyJpeg(400 + i * 10, 300),
          ),
        );
      }
      archive.add(ArchiveFile.string('info.txt', 'hello'));
      final path = '${tempDir.path}/comic.cbz';
      File(path).writeAsBytesSync(ZipEncoder().encodeBytes(archive));
      return path;
    }

    test('抽样最多 8 张、首尾都照顾到，原图与试压结果都写到临时目录', () {
      final source = writeArchive(20);
      final report = sampleCompressionPreview(
        PreviewRequest(
          sourcePath: source,
          options: const CompressionOptions(targetBytes: 1, autoTarget: true),
          tempDir: '${tempDir.path}/cache',
          maxSamples: 8,
        ),
      );
      expect(report.imageCount, 20);
      expect(report.items.length, 8);
      expect(report.failedCount, 0);
      expect(report.items.first.name, 'pages/001.jpg');
      expect(report.items.last.name, 'pages/020.jpg');
      for (final item in report.items) {
        expect(File(item.originalPath).existsSync(), isTrue);
        expect(File(item.compressedPath).existsSync(), isTrue);
        expect(item.originalBytes, File(item.originalPath).lengthSync());
        // 自动模式：长边压到不超过 1600，400 宽的原图尺寸不变
        expect(item.width, lessThanOrEqualTo(1600));
        expect(item.originalWidth, item.width);
      }
      // 整包预估是一个合理的正数（这批小图本身已达标会原样保留，所以和原包大小接近）
      expect(report.estimatedOutputBytes, greaterThan(0));
      expect(
        report.estimatedOutputBytes,
        lessThan((report.archiveSize * 1.1).round()),
      );
    });

    test('指定大小模式：试压结果不超过目标大小', () {
      final source = writeArchive(6);
      const target = 60 * 1024;
      final report = sampleCompressionPreview(
        PreviewRequest(
          sourcePath: source,
          options: const CompressionOptions(targetBytes: target),
          tempDir: '${tempDir.path}/cache2',
        ),
      );
      expect(report.items, isNotEmpty);
      for (final item in report.items) {
        expect(item.compressedBytes, lessThanOrEqualTo(target));
      }
    });

    test('Deflate 源包漫画预览：试压结果与正式压缩逐字节一致', () async {
      final pages = Archive();
      for (var i = 0; i < 6; i++) {
        pages.add(ArchiveFile.bytes('p$i.jpg', makeNoisyJpeg(2200, 1600, quality: 30)));
      }
      final src = '${tempDir.path}/preview_def_src.zip';
      File(src).writeAsBytesSync(ZipEncoder().encodeBytes(pages));
      const opts = CompressionOptions(
        targetBytes: 1024 * 1024,
        autoTarget: true,
        preset: ContentPreset.comic,
        comicBrowseOptimize: true,
      );
      final report = sampleCompressionPreview(
        PreviewRequest(
          sourcePath: src,
          options: opts,
          tempDir: '${tempDir.path}/preview_def_cache',
          maxSamples: 4,
        ),
      );
      final out = '${tempDir.path}/preview_def_out.zip';
      final formal = await processArchive(
        ArchiveJob(sourcePath: src, outputPath: out, options: opts),
        onProgress: (_) {},
        cancel: CancelFlag(),
      );
      expect(report.items, isNotEmpty);
      for (final item in report.items) {
        final previewBytes = File(item.compressedPath).readAsBytesSync();
        final formalBytes = readArchiveEntry(out, item.name);
        expect(formalBytes, isNotNull);
        expect(previewBytes, formalBytes);
        final match = formal.images.firstWhere((x) => x.outputName == item.name);
        expect(item.quality, match.quality);
        expect(item.skipped, match.skipped);
      }
    });

    test('重复预览会清掉上一次的临时文件', () {
      final source = writeArchive(3);
      final dir = '${tempDir.path}/cache3';
      sampleCompressionPreview(
        PreviewRequest(
          sourcePath: source,
          options: const CompressionOptions(targetBytes: 1, autoTarget: true),
          tempDir: dir,
        ),
      );
      final again = sampleCompressionPreview(
        PreviewRequest(
          sourcePath: source,
          options: const CompressionOptions(targetBytes: 1, autoTarget: true),
          tempDir: dir,
          maxSamples: 2,
        ),
      );
      expect(again.items.length, 2);
      expect(Directory(dir).listSync().length, 4);
    });

    test('不是 zip 的文件抛出 ArchiveFormatException', () {
      final fake = '${tempDir.path}/fake.zip';
      File(fake).writeAsStringSync('not a zip');
      expect(
        () => sampleCompressionPreview(
          PreviewRequest(
            sourcePath: fake,
            options: const CompressionOptions(targetBytes: 1, autoTarget: true),
            tempDir: '${tempDir.path}/cache4',
          ),
        ),
        throwsA(isA<ArchiveFormatException>()),
      );
    });
  });

  group('ContentPreset', () {
    const base = CompressionOptions(targetBytes: 1024);

    test('默认使用通用预设，copyWith 与相等性包含预设', () {
      expect(base.preset, ContentPreset.general);
      final photo = base.copyWith(preset: ContentPreset.photo);
      final comic = base.copyWith(preset: ContentPreset.comic);
      expect(photo.preset, ContentPreset.photo);
      expect(comic.preset, ContentPreset.comic);
      expect(photo, isNot(base));
      expect(photo, isNot(comic));
      expect(photo, base.copyWith(preset: ContentPreset.photo));
      expect(
        photo.hashCode,
        base.copyWith(preset: ContentPreset.photo).hashCode,
      );
    });

    test('自动模式按预设选择长边与质量', () {
      final input = makeNoisyJpeg(2400, 1600);
      final general = TargetCompressor.compressToTarget(
        input,
        name: 'a.jpg',
        options: const CompressionOptions(targetBytes: 1, autoTarget: true),
      );
      final photo = TargetCompressor.compressToTarget(
        input,
        name: 'a.jpg',
        options: const CompressionOptions(
          targetBytes: 1,
          autoTarget: true,
          preset: ContentPreset.photo,
        ),
      );
      final comic = TargetCompressor.compressToTarget(
        input,
        name: 'a.jpg',
        options: const CompressionOptions(
          targetBytes: 1,
          autoTarget: true,
          preset: ContentPreset.comic,
        ),
      );
      expect(general.width, 1600);
      expect(general.quality, kAutoQuality);
      expect(photo.width, 1920);
      expect(photo.height, 1280);
      expect(photo.quality, kPhotoAutoQuality);
      expect(comic.width, 1600);
      expect(comic.height, 1067);
      expect(comic.quality, kComicAutoQuality);
    });
  });

  group('EXIF 隐私保护', () {
    // image 包解码 JPEG 时会自动旋正并清掉 orientation 标签，
    // 所以方向标签必须直接解析输出的 APP1/EXIF 原始字节来验证。
    img.ExifData extractRawExif(Uint8List bytes) {
      for (var i = 0; i + 10 < bytes.length; i++) {
        if (bytes[i] == 0xFF && bytes[i + 1] == 0xE1) {
          final len = (bytes[i + 2] << 8) | bytes[i + 3];
          if (bytes.length >= i + 2 + len &&
              String.fromCharCodes(bytes.sublist(i + 4, i + 10)) ==
                  'Exif\x00\x00') {
            return img.ExifData.fromInputBuffer(
              img.InputBuffer(
                Uint8List.sublistView(bytes, i + 10, i + 2 + len),
              ),
            );
          }
        }
      }
      return img.ExifData();
    }

    bool hasRawExif(Uint8List bytes) {
      for (var i = 0; i + 10 < bytes.length; i++) {
        if (bytes[i] == 0xFF && bytes[i + 1] == 0xE1) {
          final len = (bytes[i + 2] << 8) | bytes[i + 3];
          if (bytes.length >= i + 2 + len &&
              String.fromCharCodes(bytes.sublist(i + 4, i + 10)) ==
                  'Exif\x00\x00') {
            return true;
          }
        }
      }
      return false;
    }

    Uint8List makeExifJpeg() {
      final image = img.Image(width: 640, height: 480);
      for (var y = 0; y < 480; y++) {
        for (var x = 0; x < 640; x++) {
          image.setPixelRgb(
            x,
            y,
            (x * 3) % 256,
            (y * 2) % 256,
            ((x + y) * 2) % 256,
          );
        }
      }
      final exif = img.ExifData();
      exif.imageIfd.orientation = 6;
      exif.imageIfd.model = 'TestCam';
      exif.imageIfd.make = 'TestMake';
      exif.imageIfd[0x0132] = '2025:05:06 07:08:09';
      exif.imageIfd[0xFDE9] = 'CAM-SN-999';
      exif.exifIfd[0x9003] = '2025:05:06 07:08:09';
      exif.exifIfd[0x9004] = '2025:05:06 07:08:09';
      exif.exifIfd[0xA434] = 'TestLens 50mm';
      exif.exifIfd[0xA435] = 'LENS-SN-888';
      exif.exifIfd[0x927C] = <int>[1, 2, 3, 4]; // MakerNote
      exif.exifIfd[0x9286] = <int>[65, 66, 67]; // UserComment
      exif.gpsIfd.gpsLatitudeRef = 'N';
      exif.gpsIfd.gpsLatitude = 23.5;
      exif.gpsIfd.gpsLongitudeRef = 'E';
      exif.gpsIfd.gpsLongitude = 116.5;
      image.exif = exif;
      return img.encodeJpg(image, quality: 95);
    }

    test('默认关闭时清除 EXIF、GPS、序列号与 MakerNote', () {
      final out = TargetCompressor.compressToTarget(
        makeExifJpeg(),
        name: 'photo.jpg',
        options: const CompressionOptions(targetBytes: 1, autoTarget: true),
      );
      expect(hasRawExif(out.bytes), isFalse);
      final decoded = img.decodeImage(out.bytes)!;
      expect(decoded.exif.isEmpty, isTrue);
      expect(decoded.exif.gpsIfd.containsKey(0x0002), isFalse);
    });

    test('开启后默认只保留拍摄时间与相机参数，不含 GPS / 序列号 / MakerNote / 注释', () {
      final out = TargetCompressor.compressToTarget(
        makeExifJpeg(),
        name: 'photo.jpg',
        options: const CompressionOptions(
          targetBytes: 1,
          autoTarget: true,
          keepExif: true,
        ),
      );
      expect(out.width, 480);
      expect(out.height, 640);
      final rawExif = extractRawExif(out.bytes);
      expect(rawExif.imageIfd.orientation, 1);
      final decoded = img.decodeImage(out.bytes)!;
      // 拍摄时间
      expect(
        decoded.exif.exifIfd[0x9003]?.toString(),
        contains('2025:05:06 07:08:09'),
      );
      expect(
        decoded.exif.exifIfd[0x9004]?.toString(),
        contains('2025:05:06 07:08:09'),
      );
      expect(
        decoded.exif.imageIfd[0x0132]?.toString(),
        contains('2025:05:06 07:08:09'),
      );
      // 相机参数
      expect(decoded.exif.imageIfd[0x0110]?.toString(), 'TestCam');
      expect(decoded.exif.exifIfd[0xA434]?.toString(), 'TestLens 50mm');
      // 默认不保留的敏感项
      expect(decoded.exif.gpsIfd.containsKey(0x0002), isFalse);
      expect(decoded.exif.gpsIfd.gpsLatitude, isNull);
      expect(decoded.exif.imageIfd.containsKey(0xFDE9), isFalse);
      expect(decoded.exif.exifIfd.containsKey(0xA435), isFalse);
      expect(decoded.exif.exifIfd.containsKey(0x927C), isFalse);
      expect(decoded.exif.exifIfd.containsKey(0x9286), isFalse);
    });

    test('细分选项：只保留拍摄时间时丢弃相机参数与 GPS', () {
      final out = TargetCompressor.compressToTarget(
        makeExifJpeg(),
        name: 'photo.jpg',
        options: const CompressionOptions(
          targetBytes: 1,
          autoTarget: true,
          keepExif: true,
          keepExifTime: true,
          keepExifCamera: false,
          keepExifGps: false,
          keepExifOther: false,
        ),
      );
      final decoded = img.decodeImage(out.bytes)!;
      expect(decoded.exif.exifIfd[0x9003]?.toString(), contains('2025'));
      expect(decoded.exif.imageIfd.containsKey(0x0110), isFalse);
      expect(decoded.exif.exifIfd.containsKey(0xA434), isFalse);
      expect(decoded.exif.gpsIfd.isEmpty, isTrue);
    });

    test('细分选项：只保留 GPS 时只写定位信息', () {
      final out = TargetCompressor.compressToTarget(
        makeExifJpeg(),
        name: 'photo.jpg',
        options: const CompressionOptions(
          targetBytes: 1,
          autoTarget: true,
          keepExif: true,
          keepExifTime: false,
          keepExifCamera: false,
          keepExifGps: true,
          keepExifOther: false,
        ),
      );
      final decoded = img.decodeImage(out.bytes)!;
      expect(decoded.exif.gpsIfd.gpsLatitude, closeTo(23.5, 0.001));
      expect(decoded.exif.gpsIfd.gpsLongitude, closeTo(116.5, 0.001));
      expect(decoded.exif.exifIfd[0x9003], isNull);
      expect(decoded.exif.imageIfd.containsKey(0x0110), isFalse);
      expect(decoded.exif.exifIfd.containsKey(0x927C), isFalse);
    });

    test('显式勾选“其他扩展信息”才保留序列号与 MakerNote', () {
      final out = TargetCompressor.compressToTarget(
        makeExifJpeg(),
        name: 'photo.jpg',
        options: const CompressionOptions(
          targetBytes: 1,
          autoTarget: true,
          keepExif: true,
          keepExifTime: false,
          keepExifCamera: false,
          keepExifGps: false,
          keepExifOther: true,
        ),
      );
      final decoded = img.decodeImage(out.bytes)!;
      expect(decoded.exif.imageIfd[0xFDE9]?.toString(), 'CAM-SN-999');
      expect(decoded.exif.exifIfd[0xA435]?.toString(), 'LENS-SN-888');
      expect(decoded.exif.exifIfd.containsKey(0x927C), isTrue);
      expect(decoded.exif.exifIfd.containsKey(0x9286), isTrue);
      // 未勾选的时间、相机参数与 GPS 仍被丢弃
      expect(decoded.exif.exifIfd.containsKey(0x9003), isFalse);
      expect(decoded.exif.imageIfd.containsKey(0x0110), isFalse);
      expect(decoded.exif.gpsIfd.isEmpty, isTrue);
    });

    test('所有细分项都关闭时不写入任何 EXIF', () {
      final out = TargetCompressor.compressToTarget(
        makeExifJpeg(),
        name: 'photo.jpg',
        options: const CompressionOptions(
          targetBytes: 1,
          autoTarget: true,
          keepExif: true,
          keepExifTime: false,
          keepExifCamera: false,
          keepExifGps: false,
          keepExifOther: false,
        ),
      );
      expect(hasRawExif(out.bytes), isFalse);
      expect(img.decodeImage(out.bytes)!.exif.isEmpty, isTrue);
    });

    test('keepExifYear 仅匹配拍摄年份时保留', () {
      final mismatch = TargetCompressor.compressToTarget(
        makeExifJpeg(),
        name: 'photo.jpg',
        options: const CompressionOptions(
          targetBytes: 1,
          autoTarget: true,
          keepExif: true,
          keepExifYear: 2024,
        ),
      );
      expect(hasRawExif(mismatch.bytes), isFalse);
      expect(img.decodeImage(mismatch.bytes)!.exif.isEmpty, isTrue);

      final match = TargetCompressor.compressToTarget(
        makeExifJpeg(),
        name: 'photo.jpg',
        options: const CompressionOptions(
          targetBytes: 1,
          autoTarget: true,
          keepExif: true,
          keepExifGps: true,
          keepExifYear: 2025,
        ),
      );
      final rawExif = extractRawExif(match.bytes);
      expect(rawExif.imageIfd.orientation, 1);
      final decoded = img.decodeImage(match.bytes)!;
      expect(decoded.exif.exifIfd[0x9003]?.toString(), contains('2025'));
      expect(decoded.exif.gpsIfd.gpsLatitude, closeTo(23.5, 0.001));
    });

    test('阅读优化开启保留时按细分项写回，方向重置且不含 GPS', () {
      final out = TargetCompressor.compressToTarget(
        makeExifJpeg(),
        name: 'photo.jpg',
        options: const CompressionOptions(
          targetBytes: 1,
          readerOptimize: true,
          keepExif: true,
        ),
      );
      final rawExif = extractRawExif(out.bytes);
      expect(rawExif.imageIfd.orientation, 1);
      final decoded = img.decodeImage(out.bytes)!;
      expect(decoded.exif.exifIfd[0x9003]?.toString(), contains('2025'));
      expect(decoded.exif.gpsIfd.isEmpty, isTrue);
    });

    test('默认关闭时，原本可直通的达标原图也会重新编码以清除 EXIF', () {
      final input = makeExifJpeg();
      final out = TargetCompressor.compressToTarget(
        input,
        name: 'photo.jpg',
        options: const CompressionOptions(targetBytes: 10 * 1024 * 1024),
      );
      expect(out.passthrough, isFalse);
      expect(hasRawExif(out.bytes), isFalse);
      expect(img.decodeImage(out.bytes)!.exif.isEmpty, isTrue);
    });

    test('只保留拍摄时间时，原本可直通的原图同样重新编码过滤 EXIF', () {
      final out = TargetCompressor.compressToTarget(
        makeExifJpeg(),
        name: 'photo.jpg',
        options: const CompressionOptions(
          targetBytes: 10 * 1024 * 1024,
          keepExif: true,
          keepExifTime: true,
          keepExifCamera: false,
        ),
      );
      expect(out.passthrough, isFalse);
      final decoded = img.decodeImage(out.bytes)!;
      expect(decoded.exif.exifIfd[0x9003]?.toString(), contains('2025'));
      expect(decoded.exif.gpsIfd.isEmpty, isTrue);
      expect(decoded.exif.imageIfd.containsKey(0x0110), isFalse);
    });

    test('PNG 输出不写入 EXIF', () {
      final png = img.encodePng(img.Image(width: 64, height: 64));
      final out = TargetCompressor.compressToTarget(
        png,
        name: 'a.png',
        options: const CompressionOptions(targetBytes: 1, autoTarget: true),
      );
      expect(out.format, 'png');
      expect(img.decodeImage(out.bytes)!.exif.isEmpty, isTrue);
    });

    test('content-preset 相等性与 copyWith 覆盖 EXIF 细分选项', () {
      const base = CompressionOptions(targetBytes: 1024);
      expect(base.keepExif, isFalse);
      expect(base.keepExifTime, isTrue);
      expect(base.keepExifCamera, isTrue);
      expect(base.keepExifGps, isFalse);
      expect(base.keepExifOther, isFalse);
      expect(base.keepExifYear, isNull);
      final kept = base.copyWith(
        keepExif: true,
        keepExifGps: true,
        keepExifYear: 2025,
      );
      expect(kept.keepExif, isTrue);
      expect(kept.keepExifGps, isTrue);
      expect(kept.keepExifYear, 2025);
      expect(kept, isNot(base));
      expect(
        kept,
        base.copyWith(keepExif: true, keepExifGps: true, keepExifYear: 2025),
      );
      expect(kept.copyWith(clearKeepExifYear: true).keepExifYear, isNull);
    });
  });

  group('漫画浏览优化（统一基线 4:2:0）', () {
    img.Image makeComic(int w, int h) {
      final im = img.Image(width: w, height: h);
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          final line =
              (x ~/ 24 + y ~/ 24) % 2 == 0 && (x % 24 < 2 || y % 24 < 2);
          final r = line ? 20 : (x < w ~/ 2 ? 245 : 230);
          final g = line ? 20 : (y < h ~/ 2 ? 240 : 120);
          final b = line ? 20 : (x % 80 < 40 ? 235 : 60);
          im.setPixelRgb(x, y, r, g, b);
        }
      }
      return im;
    }

    void expectBaseline420(Uint8List b, String label) {
      var i = 2;
      var sof0 = false;
      var sof2 = false;
      while (i + 4 <= b.length && b[i] == 0xFF) {
        final m = b[i + 1];
        if (m == 0xDA || m == 0xD9) break;
        final len = (b[i + 2] << 8) | b[i + 3];
        if (m == 0xC0) {
          sof0 = true;
          if (b[i + 9] == 3) {
            expect(b[i + 11], 0x22, reason: '$label 应为 4:2:0（Y 采样）');
            expect(b[i + 14], 0x11, reason: '$label 应为 4:2:0（Cb 采样）');
            expect(b[i + 17], 0x11, reason: '$label 应为 4:2:0（Cr 采样）');
          }
        }
        if (m == 0xC2) sof2 = true;
        i += 2 + len;
      }
      expect(sof0, isTrue, reason: '$label 应为基线 SOF0');
      expect(sof2, isFalse, reason: '$label 不应为渐进式');
    }

    test('普通漫画自动模式统一 4:2:0 基线编码，4:4:4 原图只编码一次', () {
      final original = img.encodeJpg(
        makeComic(800, 600),
        quality: 95,
        chroma: img.JpegChroma.yuv444,
      );
      TargetCompressor.debugJpegEncodeCount = 0;
      final out = TargetCompressor.compressToTarget(
        original,
        name: 'comic.jpg',
        options: const CompressionOptions(
          targetBytes: 1,
          autoTarget: true,
          preset: ContentPreset.comic,
          comicBrowseOptimize: true,
        ),
      );
      expect(out.format, 'jpeg');
      expect(TargetCompressor.debugJpegEncodeCount, 1);
      expect(out.quality, kComicAutoQuality);
      expectBaseline420(out.bytes, '漫画自动模式');
    });

    test('漫画浏览优化下，低质量 4:4:4 原图也绝不越压越大', () {
      final original = img.encodeJpg(
        makeComic(800, 600),
        quality: 10,
        chroma: img.JpegChroma.yuv444,
      );
      final out = TargetCompressor.compressToTarget(
        original,
        name: 'comic.jpg',
        options: const CompressionOptions(
          targetBytes: 1,
          autoTarget: true,
          preset: ContentPreset.comic,
          comicBrowseOptimize: true,
        ),
      );
      expect(out.bytes.length, lessThanOrEqualTo(original.length));
      if (out.passthrough) {
        // 降到下限仍比原图大：原样保留，但日志会通过 passthrough 明确标记。
        expect(out.bytes, original);
      } else {
        expect(out.format, 'jpeg');
        expect(out.quality, lessThan(kComicAutoQuality));
        expectBaseline420(out.bytes, '低质量 4:4:4 原图');
      }
    });

    test('漫画浏览优化下，重编码变大时逐档降质量，不增加体积', () {
      final original = img.encodeJpg(
        makeComic(1200, 1700),
        quality: 55,
        chroma: img.JpegChroma.yuv444,
      );
      final out = TargetCompressor.compressToTarget(
        original,
        name: 'tight_comic.jpg',
        options: const CompressionOptions(
          targetBytes: 1,
          autoTarget: true,
          preset: ContentPreset.comic,
          comicBrowseOptimize: true,
        ),
      );
      expect(out.bytes.length, lessThanOrEqualTo(original.length));
      if (!out.passthrough) {
        expect(out.quality, lessThanOrEqualTo(85));
        expectBaseline420(out.bytes, '重编码变大的漫画页');
      }
    });

    test('漫画浏览优化：降到质量下限 70 仍压不小就原样保留，不再硬降到 q30', () {
      // 模拟 WebP 这类本身已经压得很紧的漫画原页：4:4:4、低质量、尺寸不超标。
      final base = img.decodeJpg(makeNoisyJpeg(800, 600))!;
      final original = img.encodeJpg(
        base,
        quality: 40,
        chroma: img.JpegChroma.yuv444,
      );
      TargetCompressor.debugJpegEncodeCount = 0;
      final out = TargetCompressor.compressToTarget(
        original,
        name: 'webp_like.jpg',
        options: const CompressionOptions(
          targetBytes: 1,
          autoTarget: true,
          preset: ContentPreset.comic,
          comicBrowseOptimize: true,
        ),
      );
      expect(out.passthrough, isTrue);
      expect(out.bytes, original);
      // 只试了 85、78、70 三档就停手，不再往 62～30 继续降。
      expect(TargetCompressor.debugJpegEncodeCount, lessThanOrEqualTo(3));
    });

    test('漫画浏览优化：高清原页保留到 2560，普通页仍压到 1600', () {
      const opts = CompressionOptions(
        targetBytes: 1,
        autoTarget: true,
        preset: ContentPreset.comic,
        comicBrowseOptimize: true,
      );
      final hi = makeNoisyJpeg(1800, 3000);
      final outHi = TargetCompressor.compressToTarget(
        hi,
        name: 'hi.jpg',
        options: opts,
      );
      expect(outHi.passthrough, isFalse);
      expect(outHi.height, kComicHiResLongEdge);
      expect(outHi.width, 1536);

      final normal = makeNoisyJpeg(1280, 2280);
      final outNormal = TargetCompressor.compressToTarget(
        normal,
        name: 'normal.jpg',
        options: opts,
      );
      expect(outNormal.height, kComicAutoLongEdge);
      expect(outNormal.width, 898);

      // 手动指定最大长边时以用户设置为准（取更小的那个）。
      final outManual = TargetCompressor.compressToTarget(
        hi,
        name: 'hi_manual.jpg',
        options: opts.copyWith(maxLongEdge: 1920),
      );
      expect(outManual.height, 1920);
      expect(outManual.width, 1152);
    });

    test('超大低质量 4:4:4 漫画页需要缩尺寸时，即使降档仍更大也不原样直通', () {
      final im = img.Image(width: 2000, height: 1500);
      final rnd = math.Random(3);
      for (var y = 0; y < im.height; y++) {
        for (var x = 0; x < im.width; x++) {
          final base = (math.sin(x / 18.0) * 100 + math.cos(y / 14.0) * 100)
                  .round() +
              128;
          im.setPixelRgb(
            x,
            y,
            (base + rnd.nextInt(40)).clamp(0, 255),
            (base + rnd.nextInt(40)).clamp(0, 255),
            (base + rnd.nextInt(40)).clamp(0, 255),
          );
        }
      }
      final lowQ = img.encodeJpg(im, quality: 1, chroma: img.JpegChroma.yuv444);
      final out = TargetCompressor.compressToTarget(
        lowQ,
        name: 'big_lowq.jpg',
        options: const CompressionOptions(
          targetBytes: 1,
          autoTarget: true,
          preset: ContentPreset.comic,
          comicBrowseOptimize: true,
        ),
      );
      expect(out.passthrough, isFalse);
      expect(math.max(out.width, out.height), kComicAutoLongEdge);
      expectBaseline420(out.bytes, '超大低质量漫画页');
    });

    test('指定大小模式下，4:4:4 旧漫画页即使远小于目标也会重编码为 4:2:0', () {
      final original = img.encodeJpg(
        makeComic(800, 1120),
        quality: 85,
        chroma: img.JpegChroma.yuv444,
      );
      final out = TargetCompressor.compressToTarget(
        original,
        name: 'old_comic.jpg',
        options: const CompressionOptions(
          targetBytes: 5 * 1024 * 1024,
          preset: ContentPreset.photo,
          comicBrowseOptimize: true,
        ),
      );
      expect(out.passthrough, isFalse);
      expect(out.format, 'jpeg');
      expect(out.quality, kComicAutoQuality);
      expect(out.width, 800);
      expect(out.height, 1120);
      expectBaseline420(out.bytes, '指定大小模式旧漫画');
    });

    test('指定大小模式下，已符合标准的 4:2:0 JPEG 仍然原样复用', () {
      final original = img.encodeJpg(
        makeComic(800, 1120),
        quality: 85,
        chroma: img.JpegChroma.yuv420,
      );
      final out = TargetCompressor.compressToTarget(
        original,
        name: 'ready_comic.jpg',
        options: const CompressionOptions(
          targetBytes: 5 * 1024 * 1024,
          preset: ContentPreset.photo,
          comicBrowseOptimize: true,
        ),
      );
      expect(out.passthrough, isTrue);
      expect(out.bytes, original);
    });

    test('漫画浏览优化下超大页图在指定大小模式也会限制到长边 1600', () {
      final original = img.encodeJpg(
        makeComic(1200, 1800),
        quality: 85,
        chroma: img.JpegChroma.yuv420,
      );
      final out = TargetCompressor.compressToTarget(
        original,
        name: 'big_comic.jpg',
        options: const CompressionOptions(
          targetBytes: 5 * 1024 * 1024,
          preset: ContentPreset.comic,
          comicBrowseOptimize: true,
        ),
      );
      expect(out.format, 'jpeg');
      expect(math.max(out.width, out.height), 1600);
      expectBaseline420(out.bytes, '超大漫画页');
    });
  });

  test('压缩包内图片条目的修改时间保持不变', () async {
    final dir = Directory.systemTemp.createTempSync('zip_time_test_');
    try {
      final src = '${dir.path}/in.zip';
      final writer = ZipWriter.create(src);
      writer.addStored(
        'a/001.jpg',
        makeNoisyJpeg(800, 600),
        modTime: 0x6A2B,
        modDate: 0x5C71,
      );
      writer.finish();
      final out = '${dir.path}/out.zip';
      await processArchive(
        ArchiveJob(
          sourcePath: src,
          outputPath: out,
          options: const CompressionOptions(targetBytes: 100 * 1024),
        ),
        onProgress: (_) {},
        cancel: CancelFlag(),
      );
      final reader = ZipReader.open(out);
      try {
        final entry = reader.entries.firstWhere((e) => e.name == 'a/001.jpg');
        expect(entry.modTime, 0x6A2B);
        expect(entry.modDate, 0x5C71);
      } finally {
        reader.close();
      }
    } finally {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    }
  });

  test('像素上限覆盖常见 5760×7680 与 6750×9000 高清图', () {
    expect(kMaxSafePixels, greaterThanOrEqualTo(6750 * 9000));
    expect(kMaxSafePixels, greaterThanOrEqualTo(5760 * 7680));
    expect(kMaxSafePixels, greaterThanOrEqualTo(7344 * 9792));
    expect(kMaxSafePixels, greaterThanOrEqualTo(11648 * 8736));
  });

  group('WebP 尺寸解析', () {
    Uint8List webpHeader(String fourcc, List<int> body) {
      final b = Uint8List(30);
      b.setAll(0, 'RIFF'.codeUnits);
      b.setAll(8, 'WEBP'.codeUnits);
      b.setAll(12, fourcc.codeUnits);
      b.setAll(20, body);
      return b;
    }

    test('VP8X 扩展格式', () {
      final b = webpHeader('VP8X', [0, 0, 0, 0]);
      // 宽 5000（4999）、高 4000（3999），24 位小端。
      b[24] = 4999 & 0xFF;
      b[25] = (4999 >> 8) & 0xFF;
      b[26] = (4999 >> 16) & 0xFF;
      b[27] = 3999 & 0xFF;
      b[28] = (3999 >> 8) & 0xFF;
      b[29] = (3999 >> 16) & 0xFF;
      expect(TargetCompressor.readImageDimensions(b), (5000, 4000));
    });

    test('VP8 有损格式', () {
      final b = webpHeader('VP8 ', [0, 0, 0, 0x9D, 0x01, 0x2A, 0, 0, 0, 0]);
      b[26] = 1920 & 0xFF;
      b[27] = (1920 >> 8) & 0x3F;
      b[28] = 1080 & 0xFF;
      b[29] = (1080 >> 8) & 0x3F;
      expect(TargetCompressor.readImageDimensions(b), (1920, 1080));
    });

    test('VP8L 无损格式', () {
      final bits = (800 - 1) | ((600 - 1) << 14);
      final b = Uint8List(25);
      b.setAll(0, 'RIFF'.codeUnits);
      b.setAll(8, 'WEBP'.codeUnits);
      b.setAll(12, 'VP8L'.codeUnits);
      b[20] = 0x2F;
      b[21] = bits & 0xFF;
      b[22] = (bits >> 8) & 0xFF;
      b[23] = (bits >> 16) & 0xFF;
      b[24] = (bits >> 24) & 0xFF;
      expect(TargetCompressor.readImageDimensions(b), (800, 600));
    });

    test('截断或长度不足时返回 null 不越界', () {
      expect(TargetCompressor.readImageDimensions(Uint8List(10)), isNull);
      final short = Uint8List.fromList(<int>[
        ...'RIFF'.codeUnits,
        0,
        0,
        0,
        0,
        ...'WEBPVP8X'.codeUnits,
      ]);
      expect(TargetCompressor.readImageDimensions(short), isNull);
      final unknown = Uint8List.fromList(<int>[
        ...'RIFF'.codeUnits,
        0,
        0,
        0,
        0,
        ...'WEBPAAAA'.codeUnits,
        ...List.filled(12, 0),
      ]);
      expect(TargetCompressor.readImageDimensions(unknown), isNull);
    });

    test('超大 WebP 在解码前给出尺寸过大提示', () {
      final b = webpHeader('VP8X', [0, 0, 0, 0]);
      b[24] = 0xFF;
      b[25] = 0xFF;
      b[26] = 0x0F;
      b[27] = 0xFF;
      b[28] = 0xFF;
      b[29] = 0x0F;
      expect(
        () => TargetCompressor.compressToTarget(
          b,
          name: 'huge.webp',
          options: const CompressionOptions(targetBytes: 1, autoTarget: true),
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('图片尺寸过大'),
          ),
        ),
      );
    });
  });
}
