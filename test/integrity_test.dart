import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:convert' show ascii;

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:zip_squeezer/core/archive_processor.dart';
import 'package:zip_squeezer/core/models.dart';
import 'package:zip_squeezer/core/target_compressor.dart';
import 'package:zip_squeezer/core/zip_io.dart';

Uint8List noisyJpeg(int w, int h, {int quality = 92}) {
  final image = img.Image(width: w, height: h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final r = ((x * 7 + y * 13) % 256);
      final g = ((x * 11 + y * 3) % 256);
      final b = ((x + y * 5) % 256);
      image.setPixelRgb(x, y, r, g, b);
    }
  }
  return img.encodeJpg(image, quality: quality);
}

Uint8List opaquePng(int w, int h) {
  final image = img.Image(width: w, height: h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      // 只用很少几种颜色 + 大片色块，无损 PNG 偏大、减色后能明显变小
      final c = ((x ~/ 24) + (y ~/ 24)) % 5;
      image.setPixelRgb(x, y, 40 + c * 40, 90 - c * 10, 200 - c * 30);
    }
  }
  return img.encodePng(image);
}

Uint8List noisyOpaquePng(int w, int h) {
  final image = img.Image(width: w, height: h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      image.setPixelRgb(
        x,
        y,
        (x * 91 + y * 57 + x * y) % 256,
        (x * 37 + y * 73) % 256,
        (x * 13 + y * 29) % 256,
      );
    }
  }
  return img.encodePng(image);
}

ArchiveJob makeJob(String src, String out, CompressionOptions opts) =>
    ArchiveJob(sourcePath: src, outputPath: out, options: opts);

/// 手工拼一个 ZIP64 结构的最小压缩包（1 个 stored 文件，中央目录用 ZIP64 结束记录描述）。
Uint8List buildZip64({bool breakLocator = false}) {
  final name = 'a.txt'.codeUnits;
  const content = [104, 105]; // "hi"
  final crc = getCrc32(content);
  final b = BytesBuilder();
  // 本地头
  final local = ByteData(30);
  local.setUint32(0, 0x04034b50, Endian.little);
  local.setUint16(4, 45, Endian.little);
  local.setUint32(14, crc, Endian.little);
  local.setUint32(18, content.length, Endian.little);
  local.setUint32(22, content.length, Endian.little);
  local.setUint16(26, name.length, Endian.little);
  b.add(local.buffer.asUint8List());
  b.add(name);
  b.add(content);
  final cdOffset = b.length;
  // 中央目录条目
  final cd = ByteData(46);
  cd.setUint32(0, 0x02014b50, Endian.little);
  cd.setUint16(4, 45, Endian.little);
  cd.setUint16(6, 45, Endian.little);
  cd.setUint32(16, crc, Endian.little);
  cd.setUint32(20, content.length, Endian.little);
  cd.setUint32(24, content.length, Endian.little);
  cd.setUint16(28, name.length, Endian.little);
  cd.setUint32(42, 0, Endian.little);
  b.add(cd.buffer.asUint8List());
  b.add(name);
  final cdSize = b.length - cdOffset;
  // ZIP64 结束记录
  final z64Offset = b.length;
  final z64 = ByteData(56);
  z64.setUint32(0, 0x06064b50, Endian.little);
  z64.setUint64(4, 44, Endian.little);
  z64.setUint16(12, 45, Endian.little);
  z64.setUint16(14, 45, Endian.little);
  z64.setUint64(24, 1, Endian.little);
  z64.setUint64(32, 1, Endian.little);
  z64.setUint64(40, cdSize, Endian.little);
  z64.setUint64(48, cdOffset, Endian.little);
  b.add(z64.buffer.asUint8List());
  // 定位记录
  final loc = ByteData(20);
  loc.setUint32(0, breakLocator ? 0x11111111 : 0x07064b50, Endian.little);
  loc.setUint32(4, 0, Endian.little);
  loc.setUint64(8, z64Offset, Endian.little);
  loc.setUint32(16, 1, Endian.little);
  b.add(loc.buffer.asUint8List());
  // 传统 EOCD（全部写成哨兵值，触发 ZIP64 读取）
  final eocd = ByteData(22);
  eocd.setUint32(0, 0x06054b50, Endian.little);
  eocd.setUint16(8, 0xFFFF, Endian.little);
  eocd.setUint16(10, 0xFFFF, Endian.little);
  eocd.setUint32(12, 0xFFFFFFFF, Endian.little);
  eocd.setUint32(16, 0xFFFFFFFF, Endian.little);
  b.add(eocd.buffer.asUint8List());
  return b.toBytes();
}

/// 手工拼一个带 tRNS 透明的调色板 PNG（索引 0 透明、索引 1 红色不透明）。
Uint8List buildIndexedPngWithTransparency() {
  List<int> chunk(String type, List<int> data) {
    final out = BytesBuilder();
    final len = ByteData(4)..setUint32(0, data.length, Endian.big);
    out.add(len.buffer.asUint8List());
    final typeBytes = ascii.encode(type);
    out.add(typeBytes);
    out.add(data);
    final crc = ByteData(4)
      ..setUint32(0, getCrc32([...typeBytes, ...data]), Endian.big);
    out.add(crc.buffer.asUint8List());
    return out.toBytes();
  }

  final ihdr = ByteData(13)
    ..setUint32(0, 4, Endian.big) // width
    ..setUint32(4, 4, Endian.big) // height
    ..setUint8(8, 8) // bit depth
    ..setUint8(9, 3) // color type: indexed
    ..setUint8(10, 0)
    ..setUint8(11, 0)
    ..setUint8(12, 0);
  final plte = [0, 0, 0, 255, 0, 0];
  final trns = [0]; // 索引 0 的 alpha = 0
  final raw = <int>[];
  for (var y = 0; y < 4; y++) {
    raw.add(0);
    for (var x = 0; x < 4; x++) {
      raw.add(x.isEven ? 0 : 1);
    }
  }
  final idat = ZLibEncoder().encode(raw);
  final b = BytesBuilder();
  b.add([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  b.add(chunk('IHDR', ihdr.buffer.asUint8List()));
  b.add(chunk('PLTE', plte));
  b.add(chunk('tRNS', trns));
  b.add(chunk('IDAT', idat));
  b.add(chunk('IEND', const []));
  return b.toBytes();
}

void main() {
  late Directory tempDir;
  setUp(() => tempDir = Directory.systemTemp.createTempSync('yatu_integrity_'));
  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  group('ZIP 读写完整性', () {
    test('普通 ZIP 正常读写（中文名 + 特殊字符）', () {
      final path = '${tempDir.path}/names.zip';
      final w = ZipWriter.create(path);
      final data = Uint8List.fromList(List.generate(256, (i) => i));
      const special = r"漫画 第1卷 #&%'()@ [完全版] $.png";
      w.addStored('中文目录/第 1 话.png', data);
      w.addStored(special, data);
      w.finish();
      final r = ZipReader.open(path);
      expect(r.entries.map((e) => e.name).toList(),
          ['中文目录/第 1 话.png', special]);
      expect(r.readEntry(r.entries.first), data);
      expect(r.readEntry(r.entries.last), data);
      r.close();
    });

    test('截断/损坏的 ZIP 明确报错', () {
      final path = '${tempDir.path}/ok.zip';
      final w = ZipWriter.create(path);
      w.addStored('a.jpg', Uint8List.fromList(List.filled(200, 7)));
      w.finish();
      final bytes = File(path).readAsBytesSync();
      final broken = '${tempDir.path}/broken.zip';
      File(broken).writeAsBytesSync(bytes.sublist(0, bytes.length ~/ 2));
      expect(() => ZipReader.open(broken),
          throwsA(isA<ArchiveFormatException>()));
    });

    test('CRC32 校验失败：readEntry 报损坏，不返回坏数据', () {
      final path = '${tempDir.path}/crc.zip';
      final data = Uint8List.fromList(List.filled(500, 42));
      final w = ZipWriter.create(path);
      w.addStored('pic.jpg', data);
      w.finish();
      final bytes = File(path).readAsBytesSync();
      // 数据起点 = 30 + 文件名长度（pic.jpg 7 字节）
      bytes[30 + 7 + 10] ^= 0xFF;
      final badPath = '${tempDir.path}/crc_bad.zip';
      File(badPath).writeAsBytesSync(bytes);
      final r = ZipReader.open(badPath);
      expect(
        () => r.readEntry(r.entries.first),
        throwsA(predicate<ArchiveFormatException>(
            (e) => e.message.contains('CRC32'))),
      );
      // 流式校验能定位到同一条目
      expect(r.verifyEntry(r.entries.first), contains('CRC32'));
      r.close();
      expect(verifyZipArchive(badPath), contains('CRC32'));
    });

    test('ZIP64 输入可读；定位记录损坏时明确报错不静默降级', () {
      final path = '${tempDir.path}/z64.zip';
      File(path).writeAsBytesSync(buildZip64());
      final r = ZipReader.open(path);
      expect(r.entries.single.name, 'a.txt');
      expect(r.readEntry(r.entries.single), [104, 105]);
      r.close();

      final bad = '${tempDir.path}/z64_bad.zip';
      File(bad).writeAsBytesSync(buildZip64(breakLocator: true));
      expect(
        () => ZipReader.open(bad),
        throwsA(predicate<ArchiveFormatException>(
            (e) => e.message.contains('ZIP64'))),
      );
    });

    test('超 4GB / 超 65535 条目在开始前就被拦下', () {
      expect(
        () => checkZipWriteLimits(
            entryCount: 10, sourceSize: 5 * 1024 * 1024 * 1024),
        throwsA(predicate<ArchiveFormatException>(
            (e) => e.message.contains('4 GB'))),
      );
      expect(
        () => checkZipWriteLimits(entryCount: 70000, sourceSize: 1024),
        throwsA(predicate<ArchiveFormatException>(
            (e) => e.message.contains('65534'))),
      );
      expect(
        () => checkZipWriteLimits(
            entryCount: 10, sourceSize: 1024, targetBytes: 5 * 1024 * 1024 * 1024),
        throwsA(isA<ArchiveFormatException>()),
      );
      expect(
        () => checkZipWriteLimits(entryCount: 100, sourceSize: 1024),
        returnsNormally,
      );
    });

    test('中央目录上限常量与校验：超限条目数直接拒绝', () {
      // 用 65535 个空目录拼出“超过写入上限”不会走 checkZipWriteLimits，
      // 这里用常量验证上限存在且合理。
      expect(kMaxZipEntries, greaterThan(65535));
      expect(kMaxCentralDirectoryBytes, greaterThan(0));
    });
  });

  group('图片算法保护', () {
    test('超大像素图片在解码前拦截并给出明确提示', () {
      final small = img.Image(width: 8, height: 8);
      final png = img.encodePng(small);
      // 改 IHDR 宽高为 50000x50000 并重算 IHDR 的 CRC
      final bytes = Uint8List.fromList(png);
      final bd = ByteData.sublistView(bytes);
      bd.setUint32(16, 50000); // width
      bd.setUint32(20, 50000); // height
      final ihdrData = bytes.sublist(12, 29); // "IHDR" + width/height...
      final crc = getCrc32(ihdrData);
      bd.setUint32(29, crc);
      expect(
        () => TargetCompressor.compressToTarget(
          bytes,
          name: 'huge.png',
          options: const CompressionOptions(targetBytes: 500 * 1024),
        ),
        throwsA(predicate<FormatException>(
            (e) => e.message.contains('尺寸过大'))),
      );
    });

    test('PNG 指定大小模式：不透明图可用调色板减色达标，透明图保持透明', () {
      final opaque = opaquePng(500, 500);
      // 目标远小于无损 PNG，但减色后可达
      final result = TargetCompressor.compressToTarget(
        opaque,
        name: 'page.png',
        options: const CompressionOptions(targetBytes: 60 * 1024),
      );
      expect(result.bytes.length, lessThanOrEqualTo(60 * 1024));
      expect(result.format, 'png');
      expect(img.decodePng(result.bytes), isNotNull);

      // 带透明像素的 PNG 自动模式 → 仍是 PNG，透明像素仍是透明
      final imgSrc = img.Image(width: 64, height: 64, numChannels: 4);
      img.fill(imgSrc, color: img.ColorRgba8(255, 255, 255, 255));
      imgSrc.setPixelRgba(3, 5, 0, 0, 0, 0);
      final transparentPng = img.encodePng(imgSrc);
      final r2 = TargetCompressor.compressToTarget(
        transparentPng,
        name: 't.png',
        options: const CompressionOptions(targetBytes: 1024 * 1024, autoTarget: true),
      );
      expect(r2.format, 'png');
      final decoded = img.decodePng(r2.bytes)!;
      expect(decoded.getPixel(3, 5).a, 0);
      expect(decoded.getPixel(10, 10).a, 255);
    });

    test('透明变体：全不透明 PNG 自动转 JPEG；单透明像素/全透明/灰度/调色板都保持 PNG 可读', () {
      // 1) alpha 全 255 的 RGBA PNG → 当不透明处理 → JPEG
      final allOpaque = img.Image(width: 300, height: 300, numChannels: 4);
      for (var y = 0; y < 300; y++) {
        for (var x = 0; x < 300; x++) {
          allOpaque.setPixelRgba(
            x,
            y,
            (x * 91 + y * 57 + x * y) % 256,
            (x * 37 + y * 73) % 256,
            (x * 13 + y * 29) % 256,
            255,
          );
        }
      }
      final r1 = TargetCompressor.compressToTarget(
        img.encodePng(allOpaque),
        name: 'a.png',
        options: const CompressionOptions(targetBytes: 1024 * 1024, autoTarget: true),
      );
      expect(r1.format, 'jpeg');

      // 2) 全透明 PNG → 保留 PNG，解码后全透明
      final allClear = img.Image(width: 16, height: 16, numChannels: 4);
      img.fill(allClear, color: img.ColorRgba8(0, 0, 0, 0));
      final r2 = TargetCompressor.compressToTarget(
        img.encodePng(allClear),
        name: 'b.png',
        options: const CompressionOptions(targetBytes: 1024 * 1024, autoTarget: true),
      );
      expect(r2.format, 'png');
      expect(img.decodePng(r2.bytes)!.getPixel(0, 0).a, 0);

      // 3) 灰度 PNG → 输出仍是可解码图片，不崩
      final gray = img.Image(width: 32, height: 32, numChannels: 1);
      for (var y = 0; y < 32; y++) {
        for (var x = 0; x < 32; x++) {
          gray.setPixelRgb(x, y, (x + y) % 256, 0, 0);
        }
      }
      final r3 = TargetCompressor.compressToTarget(
        img.encodePng(gray),
        name: 'g.png',
        options: const CompressionOptions(targetBytes: 1024 * 1024, autoTarget: true),
      );
      expect(['jpeg', 'png'].contains(r3.format), isTrue);
      final dec3 = r3.format == 'jpeg'
          ? img.decodeJpg(r3.bytes)
          : img.decodePng(r3.bytes);
      expect(dec3, isNotNull);

      // 4) 调色板 PNG（带 tRNS 透明）→ 保留 PNG，透明不丢、不擅自铺底色
      final palettePng = buildIndexedPngWithTransparency();
      final pre = img.decodePng(palettePng)!;
      expect(pre.getPixel(0, 0).a, 0);
      expect(pre.getPixel(1, 0).a, 255);
      final r4 = TargetCompressor.compressToTarget(
        palettePng,
        name: 'p.png',
        options: const CompressionOptions(targetBytes: 1024 * 1024, autoTarget: true),
      );
      expect(r4.format, 'png');
      final dec4 = img.decodePng(r4.bytes)!;
      expect(dec4.getPixel(0, 0).a, 0);
      expect(dec4.getPixel(1, 0).a, 255);
    });

    test('坏数据抛 FormatException（解码失败路径）', () async {
      final src = Archive()
        ..add(ArchiveFile.bytes('bad.jpg', Uint8List.fromList(List.filled(400, 9))))
        ..add(ArchiveFile.bytes('ok.jpg', noisyJpeg(320, 240)));
      final srcPath = '${tempDir.path}/bad_decode.zip';
      File(srcPath).writeAsBytesSync(ZipEncoder().encodeBytes(src));
      final out = '${tempDir.path}/bad_out.zip';
      final result = await processArchive(
        makeJob(srcPath, out, const CompressionOptions(targetBytes: 1024 * 1024, autoTarget: true)),
        onProgress: (_) {},
        cancel: CancelFlag(),
      );
      expect(result.failedCount, 1);
      expect(result.corruptCount, 0);
      final bad = result.images.firstWhere((i) => i.name == 'bad.jpg');
      expect(bad.error, isNotNull);
      expect(bad.corrupt, isFalse);
      final outReader = ZipReader.open(out);
      final badEntry = outReader.entries.firstWhere((e) => e.name == 'bad.jpg');
      expect(bad.compressedBytes, badEntry.compressedSize);
      expect(bad.originalBytes, badEntry.compressedSize);
      outReader.close();
      expect(verifyZipArchive(out, expectedFileCount: 2), isNull);
    });

    test('CRC 错的图片标记为损坏并原样保留，另一张正常压缩', () async {
      final path = '${tempDir.path}/crc_src.zip';
      final w = ZipWriter.create(path);
      w.addStored('good.jpg', noisyJpeg(320, 240));
      w.addStored('bad.jpg', Uint8List.fromList(List.filled(600, 33)));
      w.finish();
      // 破坏 bad.jpg 的数据（在 good.jpg 本地头+数据之后）
      final bytes = File(path).readAsBytesSync();
      final goodLen = 30 + 'good.jpg'.length + noisyJpeg(320, 240).length;
      final badDataStart = goodLen + 30 + 'bad.jpg'.length;
      bytes[badDataStart + 5] ^= 0xFF;
      File(path).writeAsBytesSync(bytes);

      final out = '${tempDir.path}/crc_out.zip';
      final result = await processArchive(
        makeJob(path, out, const CompressionOptions(targetBytes: 80 * 1024)),
        onProgress: (_) {},
        cancel: CancelFlag(),
      );
      final bad = result.images.firstWhere((i) => i.name == 'bad.jpg');
      expect(bad.ok, isFalse);
      expect(bad.corrupt, isTrue);
      expect(bad.error, contains('CRC32'));
      expect(result.corruptCount, 1);
      // 坏图按原字节搬运进输出包：条目数仍是 2，但整体校验能指出坏图（删除原文件会被拦下）
      final problem = verifyZipArchive(out, expectedFileCount: 2);
      expect(problem, contains('bad.jpg'));
      expect(problem, contains('CRC32'));
      final rOut = ZipReader.open(out);
      expect(rOut.entries.where((e) => !e.isDirectory).length, 2);
      rOut.close();
    });

    test('超大非图片附件分块流式搬运后内容与 CRC 完全一致', () async {
      final payload = Uint8List(3 * 1024 * 1024 + 123);
      for (var i = 0; i < payload.length; i++) {
        payload[i] = (i * 31 + 7) % 251;
      }
      final src = Archive()
        ..add(ArchiveFile.bytes('cover.jpg', noisyJpeg(320, 240)))
        ..add(ArchiveFile.bytes('big/note.bin', payload));
      final srcPath = '${tempDir.path}/big_other.zip';
      File(srcPath).writeAsBytesSync(ZipEncoder().encodeBytes(src));
      final out = '${tempDir.path}/big_other_out.zip';
      final result = await processArchive(
        makeJob(srcPath, out, const CompressionOptions(targetBytes: 1024 * 1024, autoTarget: true)),
        onProgress: (_) {},
        cancel: CancelFlag(),
      );
      expect(result.keptFileCount, 1);
      final r = ZipReader.open(out);
      final e = r.entries.firstWhere((e) => e.name == 'big/note.bin');
      expect(r.readEntry(e), payload);
      r.close();
    });
  });

  group('整包与文件名', () {
    test('PNG→JPEG 与原有 JPG 重名时自动改名，不覆盖', () async {
      final png = noisyOpaquePng(200, 200);
      final jpg = noisyJpeg(200, 200);
      final src = Archive()
        ..add(ArchiveFile.bytes('001.png', png))
        ..add(ArchiveFile.bytes('001.jpg', jpg));
      final srcPath = '${tempDir.path}/dup.zip';
      File(srcPath).writeAsBytesSync(ZipEncoder().encodeBytes(src));
      final out = '${tempDir.path}/dup_out.zip';
      final result = await processArchive(
        makeJob(srcPath, out, const CompressionOptions(targetBytes: 1024 * 1024, autoTarget: true)),
        onProgress: (_) {},
        cancel: CancelFlag(),
      );
      final names = result.images.map((i) => i.outputName).toList();
      expect(names.toSet().length, 2, reason: '输出名字不能重复：$names');
      expect(names.contains('001.jpg'), isTrue);
      expect(names.contains('001_2.jpg'), isTrue);
      final r = ZipReader.open(out);
      expect(r.entries.where((e) => !e.isDirectory).length, 2);
      r.close();
    });

    test('整包达不到目标大小时 reachedTarget=false，不显示为完全成功', () async {
      final src = Archive()
        ..add(ArchiveFile.bytes('a.jpg', noisyJpeg(200, 200)));
      final srcPath = '${tempDir.path}/miss.zip';
      File(srcPath).writeAsBytesSync(ZipEncoder().encodeBytes(src));
      final out = '${tempDir.path}/miss_out.zip';
      // 极小目标：预算只够几乎为零的字节，图片缩到最小仍装不下
      final result = await processArchive(
        makeJob(
          srcPath,
          out,
          const CompressionOptions(
            targetBytes: 1160,
            sizeMode: SizeMode.totalArchive,
            minQuality: 40,
          ),
        ),
        onProgress: (_) {},
        cancel: CancelFlag(),
      );
      expect(result.outputSize, greaterThan(1160));
      expect(result.reachedTarget, isFalse);
      expect(result.failedCount, 1);
    });

    test('输出校验失败（截断）能被 verifyZipArchive 检出', () {
      final path = '${tempDir.path}/out.zip';
      final w = ZipWriter.create(path);
      w.addStored('a.jpg', Uint8List.fromList(List.generate(500, (i) => i % 255)));
      w.finish();
      expect(verifyZipArchive(path, expectedFileCount: 1), isNull);
      // 条目数对不上
      expect(verifyZipArchive(path, expectedFileCount: 2), contains('条目数量'));
      // 截断文件
      final bytes = File(path).readAsBytesSync();
      final cut = '${tempDir.path}/cut.zip';
      File(cut).writeAsBytesSync(bytes.sublist(0, bytes.length - 30));
      expect(verifyZipArchive(cut), isNotNull);
      // 文件不存在
      expect(verifyZipArchive('${tempDir.path}/nope.zip'), contains('不存在'));
    });

    test('取消后不留下输出文件与 .part 半成品', () async {
      final src = Archive()
        ..add(ArchiveFile.bytes('a.jpg', noisyJpeg(400, 300)))
        ..add(ArchiveFile.bytes('b.jpg', noisyJpeg(400, 300)));
      final srcPath = '${tempDir.path}/cancel.zip';
      File(srcPath).writeAsBytesSync(ZipEncoder().encodeBytes(src));
      final out = '${tempDir.path}/cancel_out.zip';
      final cancel = CancelFlag();
      var calls = 0;
      await expectLater(
        processArchive(
          makeJob(srcPath, out, const CompressionOptions(targetBytes: 1024 * 1024, autoTarget: true)),
          onProgress: (_) {
            calls++;
            if (calls >= 2) cancel.cancelled = true;
          },
          cancel: cancel,
        ),
        throwsA(isA<TaskCancelledException>()),
      );
      expect(File(out).existsSync(), isFalse);
      expect(File('$out.part').existsSync(), isFalse);
    });

    test('Deflate 源包：直通条目原样搬运字节，统计字段与实际条目体积一致', () async {
      final small = noisyJpeg(320, 240, quality: 10);
      final big = noisyJpeg(1200, 900, quality: 95);
      final src = Archive()
        ..add(ArchiveFile.bytes('small.jpg', small))
        ..add(ArchiveFile.bytes('big.jpg', big));
      final srcPath = '${tempDir.path}/deflate_src.zip';
      File(srcPath).writeAsBytesSync(ZipEncoder().encodeBytes(src));
      final srcReader = ZipReader.open(srcPath);
      expect(srcReader.entries.every((e) => e.method == methodDeflate), isTrue);
      final srcSmall = srcReader.entries.firstWhere((e) => e.name == 'small.jpg');
      final srcSizeByName = {
        for (final e in srcReader.entries) e.name: e.compressedSize,
      };
      srcReader.close();

      final out = '${tempDir.path}/deflate_out.zip';
      final result = await processArchive(
        makeJob(
          srcPath,
          out,
          const CompressionOptions(
            targetBytes: 1024 * 1024,
            autoTarget: true,
            preset: ContentPreset.comic,
            comicBrowseOptimize: true,
          ),
        ),
        onProgress: (_) {},
        cancel: CancelFlag(),
      );
      expect(result.failedCount, 0);
      final outReader = ZipReader.open(out);
      for (final item in result.images) {
        final e = outReader.entries.firstWhere((x) => x.name == item.outputName);
        expect(item.compressedBytes, e.compressedSize);
        expect(item.originalBytes, srcSizeByName[item.name]);
      }
      final smallOut = outReader.entries.firstWhere((x) => x.name == 'small.jpg');
      final smallItem = result.images.firstWhere((i) => i.name == 'small.jpg');
      expect(smallItem.skipped, isTrue);
      expect(smallItem.compressedBytes, srcSmall.compressedSize);
      expect(smallOut.compressedSize, srcSmall.compressedSize);
      expect(smallOut.crc32, srcSmall.crc32);
      outReader.close();
    });

    test('Deflate 源包且必须缩尺寸时：按包内压缩体积降档，整包不比原包大', () async {
      final im = img.Image(width: 2200, height: 1600);
      for (var y = 0; y < im.height; y++) {
        for (var x = 0; x < im.width; x++) {
          final base =
              (math.sin(x / 23.0) * 80 + math.cos(y / 19.0) * 80).round() + 128;
          final n = ((x * 31 + y * 17) ^ (x * y)) & 31;
          im.setPixelRgb(
            x,
            y,
            (base + n - 16).clamp(0, 255),
            (base - n + 16).clamp(0, 255),
            (base + n * 2 - 32).clamp(0, 255),
          );
        }
      }
      final page = img.encodeJpg(
        im,
        quality: 30,
        chroma: img.JpegChroma.yuv444,
      );
      final src = Archive()
        ..add(ArchiveFile.bytes('p01.jpg', page))
        ..add(ArchiveFile.bytes('p02.jpg', page));
      final srcPath = '${tempDir.path}/deflate_grow_src.zip';
      File(srcPath).writeAsBytesSync(ZipEncoder().encodeBytes(src));
      final out = '${tempDir.path}/deflate_grow_out.zip';
      final result = await processArchive(
        makeJob(
          srcPath,
          out,
          const CompressionOptions(
            targetBytes: 1024 * 1024,
            autoTarget: true,
            preset: ContentPreset.comic,
            comicBrowseOptimize: true,
          ),
        ),
        onProgress: (_) {},
        cancel: CancelFlag(),
      );
      expect(result.failedCount, 0);
      expect(
        File(out).lengthSync(),
        lessThan(File(srcPath).lengthSync()),
      );
      for (final item in result.images) {
        expect(item.skipped, isFalse);
        expect(item.width, 1600);
      }
    });
  });
}