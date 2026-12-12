import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zip_squeezer/core/zip_io.dart';

void main() {
  late Directory tempDir;
  setUp(() => tempDir = Directory.systemTemp.createTempSync('zip_io_test_'));
  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('ZipWriter 写出的包能被 archive 包和 ZipReader 正确读回', () {
    final path = '${tempDir.path}/w.zip';
    final writer = ZipWriter.create(path);
    final data = Uint8List.fromList(List.generate(1000, (i) => i % 251));
    writer.addStored('a/b/001.jpg', data, modTime: 1, modDate: 2);
    writer.addDirectory(ZipEntryInfo(
      name: 'empty/',
      rawName: Uint8List.fromList('empty/'.codeUnits),
      flags: 0,
      method: 0,
      modTime: 0,
      modDate: 0,
      crc32: 0,
      compressedSize: 0,
      uncompressedSize: 0,
      localHeaderOffset: 0,
    ));
    final size = writer.finish();
    expect(size, File(path).lengthSync());

    // 自家读取器
    final reader = ZipReader.open(path);
    expect(reader.entries.map((e) => e.name).toList(), ['a/b/001.jpg', 'empty/']);
    expect(reader.readEntry(reader.entries.first), data);
    reader.close();

    // archive 包（第三方校验）
    final archive = ZipDecoder().decodeBytes(File(path).readAsBytesSync());
    expect(archive.files.map((f) => f.name).toList(), ['a/b/001.jpg', 'empty/']);
    expect(archive.files.first.content, data);
  });

  test('archive 包生成的 deflate 包能被 ZipReader 读出并原样搬运', () {
    final src = Archive();
    final payload = Uint8List.fromList(List.generate(5000, (i) => (i * 7) % 256));
    src.add(ArchiveFile.bytes('info.txt', payload));
    src.add(ArchiveFile.bytes('pic/001.jpg', payload));
    src.add(ArchiveFile.directory('dir/'));
    final srcPath = '${tempDir.path}/src.zip';
    File(srcPath).writeAsBytesSync(ZipEncoder().encodeBytes(src));

    final reader = ZipReader.open(srcPath);
    expect(reader.entries.length, 3);
    for (final e in reader.entries) {
      if (e.isFile) {
        expect(reader.readEntry(e), payload);
      }
    }

    // 全部原样搬运到新包，再读回校验
    final outPath = '${tempDir.path}/copy.zip';
    final w = ZipWriter.create(outPath);
    for (final e in reader.entries) {
      if (e.isDirectory) {
        w.addDirectory(e);
      } else {
        w.copyRaw(e, reader.readRawCompressed(e));
      }
    }
    w.finish();
    reader.close();

    final out = ZipDecoder().decodeBytes(File(outPath).readAsBytesSync());
    expect(out.files.where((f) => f.isFile).map((f) => f.name).toSet(), {'info.txt', 'pic/001.jpg'});
    for (final f in out.files.where((f) => f.isFile)) {
      expect(f.content, payload);
    }
  });

  test('不是 zip 时报友好错误', () {
    final fake = '${tempDir.path}/fake.zip';
    File(fake).writeAsStringSync('not a zip');
    expect(() => ZipReader.open(fake), throwsA(isA<ArchiveFormatException>()));
  });
}