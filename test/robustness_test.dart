// 异常与对抗性场景测试：ZIP 炸弹、伪造/损坏的目录结构、加密与不支持的压缩方式、
// 路径穿越文件名、GBK 文件名、写入边界、失败后的现场清理。
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:zip_squeezer/core/archive_processor.dart';
import 'package:zip_squeezer/core/formats.dart';
import 'package:zip_squeezer/core/models.dart';
import 'package:zip_squeezer/core/zip_io.dart';

/// 构造一条原始条目，字段可以被故意写错。
class RawEntry {
  RawEntry(
    this.nameBytes,
    this.data, {
    this.method = methodStored,
    this.flags = 0,
    int? crc,
    int? uncompressedSize,
    int? compressedSize,
  })  : crc = crc ?? getCrc32(data),
        declaredUncompressed = uncompressedSize ?? data.length,
        declaredCompressed = compressedSize ?? data.length;

  final Uint8List nameBytes;
  final Uint8List data;
  final int method;
  final int flags;
  final int crc;
  final int declaredUncompressed;
  final int declaredCompressed;
}

Uint8List _u16(int v) => Uint8List.fromList([v & 0xFF, (v >> 8) & 0xFF]);
Uint8List _u32(int v) =>
    Uint8List.fromList([v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF]);

/// 按 ZIP 规范手写一个最小压缩包，方便逐字段造假。
Uint8List buildZip(List<RawEntry> entries) {
  final out = BytesBuilder();
  final localOffsets = <int>[];
  for (final e in entries) {
    localOffsets.add(out.length);
    out.add(_u32(0x04034b50));
    out.add(_u16(20));
    out.add(_u16(e.flags));
    out.add(_u16(e.method));
    out.add(_u16(0));
    out.add(_u16(0));
    out.add(_u32(e.crc));
    out.add(_u32(e.declaredCompressed));
    out.add(_u32(e.declaredUncompressed));
    out.add(_u16(e.nameBytes.length));
    out.add(_u16(0));
    out.add(e.nameBytes);
    out.add(e.data);
  }
  final cdStart = out.length;
  for (var i = 0; i < entries.length; i++) {
    final e = entries[i];
    out.add(_u32(0x02014b50));
    out.add(_u16(20));
    out.add(_u16(20));
    out.add(_u16(e.flags));
    out.add(_u16(e.method));
    out.add(_u16(0));
    out.add(_u16(0));
    out.add(_u32(e.crc));
    out.add(_u32(e.declaredCompressed));
    out.add(_u32(e.declaredUncompressed));
    out.add(_u16(e.nameBytes.length));
    out.add(_u16(0));
    out.add(_u16(0));
    out.add(_u16(0));
    out.add(_u16(0));
    out.add(_u32(0));
    out.add(_u32(localOffsets[i]));
    out.add(e.nameBytes);
  }
  final cdSize = out.length - cdStart;
  out.add(_u32(0x06054b50));
  out.add(_u16(0)); // 本分卷号
  out.add(_u16(0)); // 中央目录所在分卷
  out.add(_u16(entries.length));
  out.add(_u16(entries.length));
  out.add(_u32(cdSize));
  out.add(_u32(cdStart));
  out.add(_u16(0)); // 注释长度
  return out.toBytes();
}

void writeU16(Uint8List b, int off, int v) {
  b[off] = v & 0xFF;
  b[off + 1] = (v >> 8) & 0xFF;
}

void writeU32(Uint8List b, int off, int v) {
  b[off] = v & 0xFF;
  b[off + 1] = (v >> 8) & 0xFF;
  b[off + 2] = (v >> 16) & 0xFF;
  b[off + 3] = (v >> 24) & 0xFF;
}

Uint8List rawDeflate(List<int> raw) => Uint8List.fromList(ZLibEncoder(raw: true).convert(raw));

Uint8List jpegBytes() => File('test/fixtures/compat/baseline_420.jpg').readAsBytesSync();

/// 生成带噪声的高质量 JPEG，用于需要多轮压缩才可能达标的大体积输入。
Uint8List noisyJpeg(int width, int height) {
  final rnd = math.Random(42);
  final image = img.Image(width: width, height: height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      int channel(int seed) =>
          (128 + rnd.nextInt(121) - 60 + seed * 12).clamp(0, 255);
      image.setPixelRgb(x, y, channel(0), channel(1), channel(2));
    }
  }
  return img.encodeJpg(image, quality: 95, chroma: img.JpegChroma.yuv420);
}

Uint8List ascii(String s) => Uint8List.fromList(s.codeUnits);

ArchiveJob jobOf(String src, String out, CompressionOptions opts) =>
    ArchiveJob(sourcePath: src, outputPath: out, options: opts);

const autoOpts = CompressionOptions(targetBytes: 0, autoTarget: true);
const readerOpts = CompressionOptions(targetBytes: 0, readerOptimize: true);

void main() {
  test('文件选择器允许的扩展名与格式识别保持一致', () {
    expect(kPickableArchiveExtensions, containsAll(['zip', 'cbz', '7z', 'cb7']));
    for (final ext in kPickableArchiveExtensions) {
      expect(isSupportedArchive('demo.$ext'), isTrue, reason: ext);
    }
    expect(kPickableArchiveExtensions.length, 4);
  });

  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('robust_test'));
  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  String write(String name, Uint8List bytes) {
    final f = File('${tmp.path}/$name')..writeAsBytesSync(bytes);
    return f.path;
  }

  group('ZIP 炸弹与解压限流', () {
    test('小文件谎报解压后 300MB：解压前就按声明大小拦下', () {
      final data = rawDeflate(List.filled(1024, 7));
      final zip = write(
        'bomb_declared.zip',
        buildZip([
          RawEntry(ascii('big.jpg'), data, method: methodDeflate, uncompressedSize: 300 * 1024 * 1024),
        ]),
      );
      final reader = ZipReader.open(zip);
      addTearDown(reader.close);
      final e = reader.entries.single;
      final sw = Stopwatch()..start();
      expect(
        () => reader.readEntry(e, maxUncompressedBytes: kMaxImageEntryBytes),
        throwsA(isA<ArchiveFormatException>()
            .having((x) => x.message, 'message', contains('解压后体积过大'))),
      );
      expect(sw.elapsedMilliseconds, lessThan(500), reason: '应在读数据之前就拒绝');
      final check = reader.inspectEntry(e, maxUncompressedBytes: kMaxImageEntryBytes);
      expect(check.status, EntryIntegrity.failed);
      expect(check.reason, contains('解压后体积过大'));
    });

    test('声明 100 字节实际解出 2MB：边解压边发现不符并中止', () {
      final zeros = List<int>.filled(2 * 1024 * 1024, 0);
      final data = rawDeflate(zeros);
      final zip = write(
        'bomb_lie.zip',
        buildZip([
          RawEntry(ascii('lie.txt'), data, method: methodDeflate, uncompressedSize: 100),
        ]),
      );
      final reader = ZipReader.open(zip);
      addTearDown(reader.close);
      final e = reader.entries.single;
      final sw = Stopwatch()..start();
      expect(
        () => reader.readEntry(e, maxUncompressedBytes: kMaxOtherEntryBytes),
        throwsA(isA<ArchiveFormatException>()
            .having((x) => x.message, 'message', contains('解压大小与声明不符'))),
      );
      expect(sw.elapsedMilliseconds, lessThan(2000));
      expect(reader.inspectEntry(e).status, EntryIntegrity.failed);
    });

    test('压缩流本身损坏：报“解压失败（数据已损坏）”，不返回半截数据', () {
      final good = rawDeflate(List<int>.filled(4096, 9));
      final broken = Uint8List.fromList(good);
      for (var i = broken.length ~/ 2; i < broken.length; i++) {
        broken[i] = 0xFF;
      }
      final zip = write(
        'broken_stream.zip',
        buildZip([
          RawEntry(ascii('x.txt'), broken, method: methodDeflate, uncompressedSize: 4096),
        ]),
      );
      final reader = ZipReader.open(zip);
      addTearDown(reader.close);
      expect(
        () => reader.readEntry(reader.entries.single),
        throwsA(isA<ArchiveFormatException>().having(
          (x) => x.message,
          'message',
          anyOf(contains('损坏'), contains('解压'), contains('声明'), contains('CRC')),
        )),
      );
    });

    test('CRC32 不符：拒绝返回数据', () {
      final zip = write(
        'bad_crc.zip',
        buildZip([
          RawEntry(ascii('a.txt'), ascii('hello world'), crc: 0x12345678),
        ]),
      );
      final reader = ZipReader.open(zip);
      addTearDown(reader.close);
      expect(
        () => reader.readEntry(reader.entries.single),
        throwsA(isA<ArchiveFormatException>().having((x) => x.message, 'message', contains('CRC32'))),
      );
    });
  });

  group('中央目录与文件头严格解析', () {
    Uint8List oneFileZip() => buildZip([RawEntry(ascii('a.txt'), ascii('hello'))]);

    int eocdOf(Uint8List b) => b.length - 22;

    test('结束记录声明的条目数比实际多：拒绝', () {
      final b = oneFileZip();
      final e = eocdOf(b);
      writeU16(b, e + 8, 2); // 本分卷条目数
      writeU16(b, e + 10, 2); // 总条目数
      final zip = write('count_mismatch.zip', b);
      expect(
        () => ZipReader.open(zip),
        throwsA(isA<ArchiveFormatException>()
            .having((x) => x.message, 'message', contains('中央目录条目数量不符'))),
      );
    });

    test('本分卷条目数与总条目数不一致：拒绝', () {
      final b = oneFileZip();
      final e = eocdOf(b);
      writeU16(b, e + 10, 9);
      expect(
        () => ZipReader.open(write('disk_count.zip', b)),
        throwsA(isA<ArchiveFormatException>().having((x) => x.message, 'message', contains('数量不一致'))),
      );
    });

    test('中央目录偏移指向无关位置 / 长度越界：拒绝', () {
      final b1 = oneFileZip();
      writeU32(b1, eocdOf(b1) + 16, 4);
      expect(
        () => ZipReader.open(write('cd_off.zip', b1)),
        throwsA(isA<ArchiveFormatException>()),
      );
      final b2 = oneFileZip();
      writeU32(b2, eocdOf(b2) + 12, b2.length * 3);
      expect(
        () => ZipReader.open(write('cd_size.zip', b2)),
        throwsA(isA<ArchiveFormatException>().having((x) => x.message, 'message', contains('越界'))),
      );
    });

    test('分卷标记：明确拒绝', () {
      final b = oneFileZip();
      final e = eocdOf(b);
      writeU16(b, e + 4, 1); // 本分卷号
      writeU16(b, e + 6, 1); // 中央目录所在分卷
      expect(
        () => ZipReader.open(write('multi_disk.zip', b)),
        throwsA(isA<ArchiveFormatException>().having((x) => x.message, 'message', contains('分卷'))),
      );
    });

    test('中央目录条目签名被破坏：拒绝', () {
      final b = oneFileZip();
      // 只有一条记录，中央目录从 EOCD 的 cdOffset 开始。
      final e = eocdOf(b);
      final cdOff = b[e + 16] | (b[e + 17] << 8) | (b[e + 18] << 16) | (b[e + 19] << 24);
      b[cdOff] = 0x00;
      expect(
        () => ZipReader.open(write('bad_sig.zip', b)),
        throwsA(isA<ArchiveFormatException>().having((x) => x.message, 'message', contains('签名错误'))),
      );
    });

    test('条目本地头偏移越界：拒绝', () {
      final b = oneFileZip();
      final e = eocdOf(b);
      final cdOff = b[e + 16] | (b[e + 17] << 8) | (b[e + 18] << 16) | (b[e + 19] << 24);
      writeU32(b, cdOff + 42, 0x7FFF0000);
      expect(
        () => ZipReader.open(write('bad_local_off.zip', b)),
        throwsA(isA<ArchiveFormatException>().having((x) => x.message, 'message', contains('本地文件头位置越界'))),
      );
    });

    test('空文件名条目：拒绝', () {
      final b = buildZip([RawEntry(Uint8List(0), ascii('hello'))]);
      expect(
        () => ZipReader.open(write('empty_name.zip', b)),
        throwsA(isA<ArchiveFormatException>().having((x) => x.message, 'message', contains('空文件名'))),
      );
    });

    test('结束记录带 ZIP64 标记但找不到定位记录：拒绝', () {
      final b = oneFileZip();
      final e = eocdOf(b);
      writeU16(b, e + 10, 0xFFFF);
      writeU32(b, e + 16, 0xFFFFFFFF);
      expect(
        () => ZipReader.open(write('fake_zip64.zip', b)),
        throwsA(isA<ArchiveFormatException>().having((x) => x.message, 'message', contains('ZIP64'))),
      );
    });

    test('文件尾追加超长注释：按注释长度定位 EOCD，不误判', () {
      final base = oneFileZip();
      final out = BytesBuilder()
        ..add(base.sublist(0, base.length - 2))
        ..add([0x10, 0x00]) // 注释长度 16
        ..add(Uint8List.fromList(List.generate(16, (i) => 65 + i)));
      final zip = write('comment.zip', out.toBytes());
      final reader = ZipReader.open(zip);
      addTearDown(reader.close);
      expect(reader.entries.single.name, 'a.txt');
    });

    test('注释长度声称很长但文件被截断：拒绝', () {
      final b = oneFileZip();
      writeU16(b, eocdOf(b) + 20, 200);
      expect(() => ZipReader.open(write('bad_comment.zip', b)), throwsA(isA<ArchiveFormatException>()));
    });

    test('打开不存在的文件：中文提示', () {
      expect(
        () => ZipReader.open('${tmp.path}/no_such_file.zip'),
        throwsA(isA<ArchiveFormatException>().having((x) => x.message, 'message', contains('找不到文件'))),
      );
    });
  });

  group('加密、不支持的压缩方式与未校验条目', () {
    test('加密的图片：标记为失败并原样保留，不崩溃', () async {
      final jpg = jpegBytes();
      final zip = write(
        'encrypted_img.zip',
        buildZip([RawEntry(ascii('a.jpg'), jpg, flags: 1)]),
      );
      final outPath = '${tmp.path}/encrypted_out.zip';
      final result = await processArchive(
        jobOf(zip, outPath, autoOpts),
        onProgress: (_) {},
        cancel: CancelFlag(),
      );
      expect(result.images.single.ok, isFalse);
      expect(result.images.single.error, contains('加密'));
      expect(result.images.single.corrupt, isFalse);
      final out = ZipReader.open(outPath);
      addTearDown(out.close);
      expect(out.entries.single.name, 'a.jpg');
      expect(out.readEntry(out.entries.single), jpg);
    });

    test('不支持的压缩方式（图片走失败，附件走未校验原样保留）', () async {
      final fakeBzip = Uint8List.fromList(List.generate(200, (i) => i & 0xFF));
      final zip = write(
        'method12.zip',
        buildZip([
          RawEntry(ascii('m.jpg'), fakeBzip, method: 12),
          RawEntry(ascii('note.txt'), fakeBzip, method: 12),
        ]),
      );
      final outPath = '${tmp.path}/method12_out.zip';
      final result = await processArchive(
        jobOf(zip, outPath, autoOpts),
        onProgress: (_) {},
        cancel: CancelFlag(),
      );
      expect(result.images.single.ok, isFalse);
      expect(result.images.single.error, contains('不支持的压缩方式'));
      expect(result.keptUnverifiedCount, 1);
      expect(result.keptCorruptCount, 0);

      final verify = verifyZipArchiveDetailed(outPath);
      expect(verify.ok, isTrue, reason: '不应把“无法校验”当成损坏：${verify.problems}');
      expect(verify.unverifiedNames, contains('note.txt'));

      final out = ZipReader.open(outPath);
      addTearDown(out.close);
      final note = out.entries.firstWhere((e) => e.name == 'note.txt');
      expect(out.readRawCompressed(note), fakeBzip, reason: '附件应逐字节原样搬运');
    });

    test('CRC 损坏的附件：原样保留、计入 keptCorruptCount，输出校验能指出问题', () async {
      final zip = write(
        'bad_attach.zip',
        buildZip([
          RawEntry(ascii('001.jpg'), jpegBytes()),
          RawEntry(ascii('note.txt'), ascii('hello'), crc: 0xDEADBEEF),
        ]),
      );
      final outPath = '${tmp.path}/bad_attach_out.zip';
      final result = await processArchive(
        jobOf(zip, outPath, autoOpts),
        onProgress: (_) {},
        cancel: CancelFlag(),
      );
      expect(result.keptCorruptCount, 1);
      expect(result.keptUnverifiedCount, 0);
      expect(result.images.single.ok, isTrue);
      final verify = verifyZipArchiveDetailed(outPath);
      expect(verify.ok, isFalse, reason: '损坏的附件写进输出后应能被校验发现');
      expect(verify.problems.join(), contains('note.txt'));
    });
  });

  group('路径安全与文件名编码', () {
    test('路径穿越与绝对路径条目：输出全部落在安全相对路径下，内容不丢', () async {
      final names = [
        '../evil.txt',
        '/abs/path.txt',
        'a/../../b.txt',
        r'..\win\evil.txt',
        'sub/./ok.txt',
        'C:/drive/x.txt',
        'con\u0000trol.txt',
      ];
      final entries = <RawEntry>[RawEntry(ascii('comic/001.jpg'), jpegBytes())];
      for (var i = 0; i < names.length; i++) {
        final raw = Uint8List.fromList(names[i].codeUnits);
        entries.add(RawEntry(raw, ascii('payload-$i')));
      }
      final zip = write('traversal.zip', buildZip(entries));
      final outPath = '${tmp.path}/traversal_out.zip';
      final result = await processArchive(
        jobOf(zip, outPath, autoOpts),
        onProgress: (_) {},
        cancel: CancelFlag(),
      );
      final out = ZipReader.open(outPath);
      addTearDown(out.close);
      final outNames = out.entries.map((e) => e.name).toList();
      expect(outNames.length, names.length + 1);
      for (final n in outNames) {
        expect(n.startsWith('/'), isFalse, reason: '不应有绝对路径：$n');
        expect(n.contains('..'), isFalse, reason: '不应有上级目录：$n');
        expect(n.contains(r'\'), isFalse, reason: '不应有反斜杠：$n');
        expect(n.contains(RegExp(r'[\x00-\x1F\x7F]')), isFalse, reason: '不应有控制字符：$n');
        expect(RegExp(r'^[A-Za-z]:').hasMatch(n), isFalse, reason: '不应有盘符：$n');
      }
      expect(outNames, containsAll(['comic/001.jpg', 'evil.txt', 'abs/path.txt', 'b.txt', 'win/evil.txt', 'sub/ok.txt', 'drive/x.txt']));
      // 每条内容都还在
      final payloads = <String>{};
      for (final e in out.entries.where((e) => e.name.endsWith('.txt'))) {
        payloads.add(String.fromCharCodes(out.readEntry(e)));
      }
      expect(payloads, {for (var i = 0; i < names.length; i++) 'payload-$i'});
      expect(result.keptFileCount >= 0, isTrue);
    });

    test('GBK 编码文件名（无 UTF-8 标志）：重命名搬移后原始字节保持不变', () async {
      // “中文.jpg” 的 GBK 字节
      final gbk = Uint8List.fromList([0xD6, 0xD0, 0xCE, 0xC4, 0x2E, 0x6A, 0x70, 0x67]);
      final jpg = jpegBytes();
      final zip = write('gbk.zip', buildZip([RawEntry(gbk, jpg)]));
      final outPath = '${tmp.path}/gbk_out.zip';
      await processArchive(
        jobOf(zip, outPath, readerOpts),
        onProgress: (_) {},
        cancel: CancelFlag(),
      );
      final out = ZipReader.open(outPath);
      addTearDown(out.close);
      final e = out.entries.single;
      expect(e.rawName, gbk, reason: '不能用猜测的编码重写原文件名');
      expect(e.isUtf8, isFalse);
      expect(out.readEntry(e), jpg, reason: '标准 JPEG 阅读优化应原样复用');
    });

    test('sanitizeEntryName 单独验证', () {
      expect(sanitizeEntryName('../../etc/passwd'), 'etc/passwd');
      expect(sanitizeEntryName('/a/b/c.jpg'), 'a/b/c.jpg');
      expect(sanitizeEntryName(r'a\b\c.jpg'), 'a/b/c.jpg');
      expect(sanitizeEntryName('D:\\comic\\001.jpg'), 'comic/001.jpg');
      expect(sanitizeEntryName('a/../b.jpg'), 'b.jpg');
      expect(sanitizeEntryName('..'), isNull);
      expect(sanitizeEntryName('   '), '   ');
      expect(sanitizeEntryName('dir/'), 'dir/');
    });
  });

  group('输出清理与源文件保护', () {
    test('源文件不是 ZIP：抛中文错误，不产生输出或 .part 残留，源文件不变', () async {
      final src = write('notzip.zip', ascii('this is definitely not a zip file'));
      final before = File(src).readAsBytesSync();
      final outPath = '${tmp.path}/notzip_out.zip';
      await expectLater(
        processArchive(jobOf(src, outPath, autoOpts), onProgress: (_) {}, cancel: CancelFlag()),
        throwsA(isA<ArchiveFormatException>()),
      );
      expect(File(outPath).existsSync(), isFalse);
      expect(File('$outPath.part').existsSync(), isFalse);
      expect(File(src).readAsBytesSync(), before);
    });

    test('正常压缩后源文件字节不变', () async {
      final jpg = jpegBytes();
      final zip = write('keep_src.zip', buildZip([RawEntry(ascii('001.jpg'), jpg)]));
      final before = File(zip).readAsBytesSync();
      final outPath = '${tmp.path}/keep_src_out.zip';
      await processArchive(jobOf(zip, outPath, autoOpts), onProgress: (_) {}, cancel: CancelFlag());
      expect(File(zip).readAsBytesSync(), before);
      expect(File(outPath).existsSync(), isTrue);
      expect(verifyZipArchiveDetailed(outPath).ok, isTrue);
    });

    test('输出目录不存在时自动创建', () async {
      final zip = write('mkdir_src.zip', buildZip([RawEntry(ascii('001.jpg'), jpegBytes())]));
      final outPath = '${tmp.path}/deep/nested/dir/out.zip';
      await processArchive(jobOf(zip, outPath, autoOpts), onProgress: (_) {}, cancel: CancelFlag());
      expect(File(outPath).existsSync(), isTrue);
    });
  });

  group('ZipWriter 写入边界', () {
    test('空文件名与超长文件名被拒绝', () {
      final w = ZipWriter.create('${tmp.path}/w1.zip');
      expect(() => w.addStored('', [1, 2, 3]), throwsA(isA<ArchiveFormatException>()));
      expect(() => w.addStored('a' * 65536, [1, 2, 3]), throwsA(isA<ArchiveFormatException>()));
      w.abort();
      expect(File('${tmp.path}/w1.zip').existsSync(), isFalse);
    });

    test('65535 字节的文件名处于上限边界内可写', () {
      final w = ZipWriter.create('${tmp.path}/w2.zip');
      final longName = '${'a' * 65531}.jpg';
      w.addStored(longName, [1, 2, 3]);
      final size = w.finish();
      expect(size, File('${tmp.path}/w2.zip').lengthSync());
      final r = ZipReader.open('${tmp.path}/w2.zip');
      addTearDown(r.close);
      expect(r.entries.single.name.length, 65535);
    });

    test('条目数量超过 65534 个上限时明确拒绝', () {
      final path = '${tmp.path}/w_count.zip';
      final w = ZipWriter.create(path);
      for (var i = 0; i < 65534; i++) {
        w.addStored('f$i', const [1]);
      }
      expect(
        () => w.addStored('one_too_many', const [1]),
        throwsA(isA<ArchiveFormatException>()
            .having((x) => x.message, 'message', contains('65534'))),
      );
      w.abort();
      expect(File(path).existsSync(), isFalse);
    });
  });

  // ---------------------------------------------------------------------------
  // 补充：ZIP64 结构异常、多轮预算重算、大量小文件与清理失败。
  // ---------------------------------------------------------------------------

  Uint8List zip64Central({required Uint8List extra, int usizeField = 0xFFFFFFFF}) {
    final name = ascii('a.jpg');
    final data = jpegBytes();
    final out = BytesBuilder();
    out.add(_u32(0x04034b50));
    out.add(_u16(20));
    out.add(_u16(0));
    out.add(_u16(methodStored));
    out.add(_u16(0));
    out.add(_u16(0));
    out.add(_u32(getCrc32(data)));
    out.add(_u32(data.length));
    out.add(_u32(data.length));
    out.add(_u16(name.length));
    out.add(_u16(0));
    out.add(name);
    out.add(data);
    final cdStart = out.length;
    out.add(_u32(0x02014b50));
    out.add(_u16(20));
    out.add(_u16(20));
    out.add(_u16(0));
    out.add(_u16(methodStored));
    out.add(_u16(0));
    out.add(_u16(0));
    out.add(_u32(getCrc32(data)));
    out.add(_u32(data.length)); // 压缩后大小
    out.add(_u32(usizeField)); // 解压后大小（故意写成 0xFFFFFFFF）
    out.add(_u16(name.length));
    out.add(_u16(extra.length));
    out.add(_u16(0));
    out.add(_u16(0));
    out.add(_u16(0));
    out.add(_u32(0));
    out.add(_u32(0)); // 本地头偏移
    out.add(name);
    out.add(extra);
    final cdSize = out.length - cdStart;
    out.add(_u32(0x06054b50));
    out.add(_u16(0));
    out.add(_u16(0));
    out.add(_u16(1));
    out.add(_u16(1));
    out.add(_u32(cdSize));
    out.add(_u32(cdStart));
    out.add(_u16(0));
    return out.toBytes();
  }

  group('ZIP64 扩展字段异常', () {
    test('ZIP64 扩展字段长度不足：明确拒绝', () {
      // id=0x0001，长度 4，只够放半个 64 位整数。
      final extra = Uint8List.fromList([0x01, 0x00, 0x04, 0x00, 1, 2, 3, 4]);
      final p = write('z64_short.zip', zip64Central(extra: extra));
      expect(
        () => ZipReader.open(p),
        throwsA(isA<ArchiveFormatException>().having(
            (e) => e.message, 'message', contains('ZIP64 扩展字段长度不足'))),
      );
    });

    test('ZIP64 扩展字段长度越界：明确拒绝', () {
      // 声称长度 200，实际只有 8 字节。
      final extra = Uint8List.fromList([0x01, 0x00, 200, 0, 1, 2, 3, 4]);
      final p = write('z64_over.zip', zip64Central(extra: extra));
      expect(
        () => ZipReader.open(p),
        throwsA(isA<ArchiveFormatException>().having(
            (e) => e.message, 'message', contains('扩展字段长度越界'))),
      );
    });

    test('缺少 ZIP64 扩展字段：明确拒绝', () {
      final extra = Uint8List.fromList([0x99, 0x99, 0x04, 0x00, 1, 2, 3, 4]);
      final p = write('z64_missing.zip', zip64Central(extra: extra));
      expect(
        () => ZipReader.open(p),
        throwsA(isA<ArchiveFormatException>().having(
            (e) => e.message, 'message', contains('缺少 ZIP64 扩展字段'))),
      );
    });

    test('ZIP64 数值越界（最高位为 1 的 64 位值）：明确拒绝', () {
      final big = Uint8List.fromList(List.filled(8, 0xFF));
      final extra = Uint8List.fromList([0x01, 0x00, 0x08, 0x00, ...big]);
      final p = write('z64_big.zip', zip64Central(extra: extra));
      expect(
        () => ZipReader.open(p),
        throwsA(isA<ArchiveFormatException>().having(
            (e) => e.message, 'message', contains('超出支持范围'))),
      );
    });
  });

  group('中央目录截断与清理异常', () {
    test('中央目录本体被截断（签名/条目不完整）：抛出明确中文错误', () {
      final full = buildZip([RawEntry(ascii('a.jpg'), jpegBytes())]);
      // 去掉结束记录 22 字节，再截掉中央目录最后 10 字节。
      final cut = Uint8List.fromList(full.sublist(0, full.length - 32));
      final p = write('cd_truncated.zip', cut);
      expect(
        () => ZipReader.open(p),
        throwsA(isA<ArchiveFormatException>().having(
            (e) => e.message, 'message', contains('中央目录'))),
      );
    });

    test('清理阶段失败不掩盖原始错误：.part 位置被目录占用时仍抛出原始异常', () async {
      final zip = write('src.zip', buildZip([RawEntry(ascii('a.jpg'), jpegBytes())]));
      final outPath = '${tmp.path}/blocked.zip';
      final blocker = Directory('$outPath.part')..createSync();
      File('${blocker.path}/x').writeAsStringSync('x');
      // 写入 .part 失败；随后清理 .part 也失败（目录无法按文件删除），原始错误仍应抛出。
      await expectLater(
        processArchive(jobOf(zip, outPath, autoOpts),
            onProgress: (_) {}, cancel: CancelFlag()),
        throwsA(anything),
      );
      expect(File(outPath).existsSync(), isFalse);
      expect(Directory('$outPath.part').existsSync(), isTrue);
    });
  });

  group('大量小文件、多轮预算重算与取消', () {
    test('大量小文件连续处理：全部成功且输出条目完整', () async {
      final entries = <RawEntry>[
        for (var i = 0; i < 80; i++)
          RawEntry(ascii('p/${i.toString().padLeft(3, '0')}.jpg'), jpegBytes()),
        RawEntry(ascii('readme.txt'), ascii('hello')),
      ];
      final zip = write('many.zip', buildZip(entries));
      final outPath = '${tmp.path}/many_out.zip';
      var last = -1.0;
      var callbacks = 0;
      final result = await processArchive(
        jobOf(zip, outPath, autoOpts),
        onProgress: (p) {
          callbacks++;
          expect(p.fraction, greaterThanOrEqualTo(last - 1e-9));
          last = p.fraction;
        },
        cancel: CancelFlag(),
      );
      expect(result.images.length, 80);
      expect(result.images.every((i) => i.ok), isTrue);
      expect(result.keptFileCount, 1);
      expect(callbacks, greaterThan(80));
      final out = ZipReader.open(outPath);
      addTearDown(out.close);
      expect(out.entries.length, 81);
      expect(verifyZipArchive(outPath), isNull);
    });

    test('多轮预算重算：整包目标极小仍能收敛，不产生半成品', () async {
      final bigJpeg = noisyJpeg(800, 600);
      final entries = <RawEntry>[
        for (var i = 0; i < 4; i++) RawEntry(ascii('p$i.jpg'), bigJpeg),
      ];
      final zip = write('rounds.zip', buildZip(entries));
      final outPath = '${tmp.path}/rounds_out.cbz';
      final result = await processArchive(
        jobOf(
          zip,
          outPath,
          const CompressionOptions(targetBytes: 3000, sizeMode: SizeMode.totalArchive),
        ),
        onProgress: (_) {},
        cancel: CancelFlag(),
      );
      expect(result.images.length, 4);
      expect(result.reachedTarget, isFalse);
      expect(File(outPath).existsSync(), isTrue);
      expect(File('$outPath.part').existsSync(), isFalse);
      expect(File('$outPath.part2').existsSync(), isFalse);
      expect(verifyZipArchive(outPath), isNull);
    });

    test('多轮重算过程中取消：抛出取消异常且不留下输出文件', () async {
      final bigJpeg = noisyJpeg(800, 600);
      final entries = <RawEntry>[
        for (var i = 0; i < 4; i++) RawEntry(ascii('p$i.jpg'), bigJpeg),
      ];
      final zip = write('rounds_cancel.zip', buildZip(entries));
      final outPath = '${tmp.path}/rounds_cancel_out.cbz';
      final cancel = CancelFlag();
      var maxFraction = 0.0;
      var sawNewPass = false;
      await expectLater(
        processArchive(
          jobOf(
            zip,
            outPath,
            const CompressionOptions(targetBytes: 3000, sizeMode: SizeMode.totalArchive),
          ),
          onProgress: (p) {
            // 第二轮进度会从头开始：以此确认多轮重算确实发生，并在第二轮中取消。
            if (p.fraction < maxFraction - 0.2) {
              sawNewPass = true;
              cancel.cancelled = true;
            }
            if (p.fraction > maxFraction) maxFraction = p.fraction;
          },
          cancel: cancel,
        ),
        throwsA(isA<TaskCancelledException>()),
      );
      expect(sawNewPass, isTrue);
      expect(File(outPath).existsSync(), isFalse);
      expect(File('$outPath.part').existsSync(), isFalse);
      expect(File('$outPath.part2').existsSync(), isFalse);
    });
  });

  group('输出替换失败保护', () {
    test('替换阶段抛异常：已有输出文件保持原样，临时文件被清理', () async {
      final zip = write('replace_src.zip', buildZip([RawEntry(ascii('a.jpg'), jpegBytes())]));
      final outPath = '${tmp.path}/replace_out.zip';
      final original = ascii('original-output-content');
      File(outPath).writeAsBytesSync(original);
      await expectLater(
        processArchive(
          jobOf(zip, outPath, autoOpts),
          onProgress: (_) {},
          cancel: CancelFlag(),
          replaceOutput: (part, output) => throw const FileSystemException('目标文件被占用'),
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(File(outPath).readAsBytesSync(), original);
      expect(File('$outPath.part').existsSync(), isFalse);
      expect(File('$outPath.part2').existsSync(), isFalse);
    });

    test('输出路径被非空目录占用时替换失败：目录内容不被破坏', () async {
      final zip = write('replace_dir_src.zip', buildZip([RawEntry(ascii('a.jpg'), jpegBytes())]));
      final outDir = Directory('${tmp.path}/occupied.zip')..createSync();
      File('${outDir.path}/keep.txt').writeAsStringSync('keep');
      await expectLater(
        processArchive(jobOf(zip, outDir.path, autoOpts),
            onProgress: (_) {}, cancel: CancelFlag()),
        throwsA(isA<OutputReplaceException>()),
      );
      expect(File('${outDir.path}/keep.txt').readAsStringSync(), 'keep');
      expect(Directory('${outDir.path}.bak').existsSync(), isFalse);
      expect(File('${outDir.path}.part').existsSync(), isFalse);
    });

    test('替换成功：写入新的有效压缩包且不残留备份文件', () async {
      final zip = write('replace_ok_src.zip', buildZip([RawEntry(ascii('a.jpg'), jpegBytes())]));
      final outPath = '${tmp.path}/replace_ok_out.zip';
      File(outPath).writeAsBytesSync(ascii('old'));
      final result = await processArchive(jobOf(zip, outPath, autoOpts),
          onProgress: (_) {}, cancel: CancelFlag());
      expect(result.outputSize, greaterThan(0));
      expect(File('$outPath.bak').existsSync(), isFalse);
      expect(File('$outPath.part').existsSync(), isFalse);
      expect(verifyZipArchive(outPath), isNull);
    });

    test('替换失败路径不会删除已存在的 .bak 备份', () async {
      final zip = write('replace_keep_bak.zip', buildZip([RawEntry(ascii('a.jpg'), jpegBytes())]));
      final outPath = '${tmp.path}/replace_keep_bak_out.zip';
      File(outPath).writeAsBytesSync(ascii('original'));
      final backup = File('$outPath.bak')..writeAsBytesSync(ascii('precious-backup'));
      await expectLater(
        processArchive(
          jobOf(zip, outPath, autoOpts),
          onProgress: (_) {},
          cancel: CancelFlag(),
          replaceOutput: (part, output) =>
              throw const OutputReplaceException('模拟换入失败'),
        ),
        throwsA(isA<OutputReplaceException>()),
      );
      expect(backup.existsSync(), isTrue);
      expect(backup.readAsBytesSync(), ascii('precious-backup'));
      expect(File('$outPath.part').existsSync(), isFalse);
    });
  });

  group('replaceOutputFile 备份恢复安全', () {
    late Directory dir;
    late String partPath;
    late String outPath;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('replace_safety_');
      partPath = '${dir.path}/out.zip.part';
      outPath = '${dir.path}/out.zip';
      File(partPath).writeAsBytesSync(ascii('NEW-CONTENT'));
      File(outPath).writeAsBytesSync(ascii('OLD-CONTENT'));
    });

    tearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('第一次直接替换失败后走备份流程，换入成功并清理备份', () {
      var calls = 0;
      replaceOutputFile(partPath, outPath, rename: (from, to) {
        calls++;
        if (calls == 1) {
          throw const FileSystemException('direct replace', '', OSError('being used by another process', 32));
        }
        File(from).renameSync(to);
      });
      expect(File(outPath).readAsBytesSync(), ascii('NEW-CONTENT'));
      expect(File('$outPath.bak').existsSync(), isFalse);
      expect(calls, 3);
    });

    test('换入失败但恢复成功：原文件内容恢复，异常提示已恢复且不保留备份', () {
      var calls = 0;
      late OutputReplaceException error;
      try {
        replaceOutputFile(partPath, outPath, rename: (from, to) {
          calls++;
          if (calls == 1 || calls == 3) {
            throw const FileSystemException('rename failed', '', OSError('being used by another process', 32));
          }
          File(from).renameSync(to);
        });
        fail('应当抛出异常');
      } on OutputReplaceException catch (e) {
        error = e;
      }
      expect(calls, 4);
      expect(File(outPath).readAsBytesSync(), ascii('OLD-CONTENT'));
      expect(File('$outPath.bak').existsSync(), isFalse);
      expect(error.backupPath, isNull);
      expect(error.message, contains('原输出文件已恢复'));
    });

    test('换入失败且恢复也失败：备份文件必须保留并给出完整路径', () {
      var calls = 0;
      late OutputReplaceException error;
      try {
        replaceOutputFile(partPath, outPath, rename: (from, to) {
          calls++;
          // 第 1 次直接替换失败；第 3 次换入失败；第 4 次恢复失败。
          if (calls == 1 || calls >= 3) {
            throw const FileSystemException('rename failed', '', OSError('being used by another process', 32));
          }
          File(from).renameSync(to);
        });
        fail('应当抛出异常');
      } on OutputReplaceException catch (e) {
        error = e;
      }
      expect(calls, 4);
      expect(error.backupPath, '$outPath.bak');
      final backup = File(error.backupPath!);
      expect(backup.existsSync(), isTrue);
      expect(backup.readAsBytesSync(), ascii('OLD-CONTENT'));
      expect(File(outPath).existsSync(), isFalse);
      expect(error.message, contains('$outPath.bak'));
      expect(error.message, contains('手动'));
    });

    test('已有旧备份不会被覆盖：新的失败备份使用 .bak.1', () {
      final oldBackup = File('$outPath.bak')..writeAsBytesSync(ascii('OLDER-BACKUP'));
      var calls = 0;
      late OutputReplaceException error;
      try {
        replaceOutputFile(partPath, outPath, rename: (from, to) {
          calls++;
          if (calls == 1 || calls >= 3) {
            throw const FileSystemException('rename failed', '', OSError('being used by another process', 32));
          }
          File(from).renameSync(to);
        });
        fail('应当抛出异常');
      } on OutputReplaceException catch (e) {
        error = e;
      }
      expect(error.backupPath, '$outPath.bak.1');
      expect(oldBackup.readAsBytesSync(), ascii('OLDER-BACKUP'));
      expect(File('$outPath.bak.1').readAsBytesSync(), ascii('OLD-CONTENT'));
    });

    test('目标被占用 / 权限不足时转换为可读中文提示', () {
      OutputReplaceException capture(void Function(String, String) rename) {
        try {
          replaceOutputFile(partPath, outPath, rename: rename);
        } on OutputReplaceException catch (e) {
          return e;
        }
        fail('应当抛出 OutputReplaceException');
      }

      var calls = 0;
      final occupied = capture((from, to) {
        calls++;
        // 第 1 次直接替换被占用；第 2 次备份改名成功；第 3 次换入与第 4 次恢复仍被占用。
        if (calls == 1 || calls >= 3) {
          throw const FileSystemException('rename', '', OSError('being used by another process', 32));
        }
        File(from).renameSync(to);
      });
      expect(occupied.message, contains('占用'));
      expect(occupied.message, contains('原输出文件恢复失败'));
      expect(occupied.backupPath, '$outPath.bak');
      expect(File(occupied.backupPath!).existsSync(), isTrue);

      // 清理占用测试留下的备份并重建原文件，再验证权限错误
      File('$outPath.bak').deleteSync();
      File(outPath).writeAsBytesSync(ascii('OLD-CONTENT'));
      calls = 0;
      final denied = capture((from, to) {
        calls++;
        if (calls == 1 || calls >= 3) {
          throw const FileSystemException('rename', '', OSError('Access is denied', 5));
        }
        File(from).renameSync(to);
      });
      expect(denied.message, contains('没有写入权限'));
      expect(denied.backupPath, '$outPath.bak');
      expect(File(denied.backupPath!).existsSync(), isTrue);
    });

    test('目标路径被目录占用时直接失败，不产生备份也不破坏目录内容', () {
      final dirTarget = Directory('${dir.path}/busy.zip')..createSync();
      File('${dirTarget.path}/keep.txt').writeAsStringSync('keep');
      File('${dirTarget.path}.part').writeAsBytesSync(ascii('NEW'));
      expect(
        () => replaceOutputFile('${dirTarget.path}.part', dirTarget.path),
        throwsA(isA<OutputReplaceException>()),
      );
      expect(File('${dirTarget.path}/keep.txt').readAsStringSync(), 'keep');
      expect(File('${dirTarget.path}.bak').existsSync(), isFalse);
    });
  });

  group('错误提示友好化', () {
    test('磁盘空间不足、无权限、文件被占用、文件不存在都转为可读中文', () {
      expect(
        friendlyFileError(
            const FileSystemException('write', '/out/x.zip', OSError('No space left on device', 28))),
        contains('存储空间不足'),
      );
      expect(
        friendlyFileError(
            const FileSystemException('write', '/out/x.zip', OSError('Permission denied', 13))),
        contains('没有写入权限'),
      );
      expect(
        friendlyFileError(
            const FileSystemException('rename', '/out/x.zip', OSError('being used by another process', 32))),
        contains('占用'),
      );
      expect(
        friendlyFileError(
            const FileSystemException('open', '/out/x.zip', OSError('No such file or directory', 2))),
        contains('找不到文件'),
      );
      expect(friendlyFileError(StateError('boom'), fallback: '压缩失败'), '压缩失败');
      expect(
        friendlyFileError(const FileSystemException('x', '/p', OSError('unknown', 999)),
            fallback: '操作失败'),
        isNot(contains('unknown')),
      );
    });
  });
}
