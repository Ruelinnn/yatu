import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zip_squeezer/core/archive_processor.dart';
import 'package:zip_squeezer/core/formats.dart';
import 'package:zip_squeezer/core/models.dart';
import 'package:zip_squeezer/core/sevenz_io.dart';
import 'package:zip_squeezer/core/zip_io.dart';

void main() {
  final fixture = File('test/fixtures/sample.7z');

  test('isSevenZipPath：扩展名 .7z/.cb7 或文件头魔数都能认出来', () {
    expect(isSevenZipPath('a/b/comic.7z'), isTrue);
    expect(isSevenZipPath('a/b/comic.CB7'), isTrue);
    expect(isSevenZipPath('a/b/comic.zip'), isFalse);
    expect(isSevenZipPath(fixture.path), isTrue);
    // 改成 .zip 后缀的 7z 也能按文件头认出来
    final disguised = '${Directory.systemTemp.path}/disguised_${DateTime.now().microsecondsSinceEpoch}.zip';
    fixture.copySync(disguised);
    addTearDown(() => File(disguised).deleteSync());
    expect(isSevenZipPath(disguised), isTrue);
  });

  test('isSupportedArchive 包含 .7z / .cb7', () {
    expect(isSupportedArchive('x.7z'), isTrue);
    expect(isSupportedArchive('x.cb7'), isTrue);
    expect(isSupportedArchive('x.zip'), isTrue);
    expect(isSupportedArchive('x.cbz'), isTrue);
    expect(isSupportedArchive('x.rar'), isFalse);
  });

  test('scanSevenZip 只读文件头就能统计图片与其它文件', () async {
    final summary = await scanSevenZip(fixture.path);
    expect(summary.imageCount, 4); // 3 张 jpg + 1 张 png
    expect(summary.otherFileCount, 1); // info.txt
    expect(summary.totalImageBytes, greaterThan(0));
    expect(summary.fileSize, fixture.lengthSync());
    expect(summary.hasImages, isTrue);
  });

  test('7z 转成临时 zip 后可走原有全部压缩流程（自动模式）', () async {
    final tempDir = Directory.systemTemp.createTempSync('sevenz_test');
    addTearDown(() => tempDir.deleteSync(recursive: true));

    final zipPath = '${tempDir.path}/converted.zip';
    final size = await convertSevenZipToZip(
      sourcePath: fixture.path,
      outputPath: zipPath,
    );
    expect(size, File(zipPath).lengthSync());

    // 转出来的 zip 能被我们的 ZipReader 正常读，条目齐全。
    final reader = ZipReader.open(zipPath);
    final names = reader.entries.where((e) => e.isFile).map((e) => e.name).toSet();
    reader.close();
    expect(names, containsAll(['comic/001.jpg', 'comic/002.jpg', 'comic/003.jpg', 'comic/004.png', 'info.txt']));

    // 再当普通 zip 压缩：自动模式，输出应为合法 zip 且更小。
    final outPath = '${tempDir.path}/out.cbz';
    final result = await processArchive(
      ArchiveJob(
        sourcePath: zipPath,
        outputPath: outPath,
        options: const CompressionOptions(targetBytes: 100 * 1024),
      ),
      onProgress: (_) {},
      cancel: CancelFlag(),
    );
    expect(result.failedCount, 0);
    expect(result.images.length, 4);
    expect(result.compressedCount, greaterThan(0));
    expect(result.outputSize, lessThan(result.originalSize));
    // 透明 PNG 在自动模式下保留为 PNG，其余转 JPEG
    final png = result.images.firstWhere((i) => i.name.endsWith('.png'));
    expect(png.outputFormat, 'png');
    final out = ZipDecoderProbe.names(outPath);
    expect(out, containsAll(['comic/001.jpg', 'comic/002.jpg', 'comic/003.jpg', 'comic/004.png', 'info.txt']));
  });

  test('损坏的 7z 给出看得懂的中文错误', () async {
    final bad = '${Directory.systemTemp.path}/bad_${DateTime.now().microsecondsSinceEpoch}.7z';
    final bytes = fixture.readAsBytesSync();
    // 截断一半，模拟下载不完整
    File(bad).writeAsBytesSync(bytes.sublist(0, bytes.length ~/ 2));
    addTearDown(() => File(bad).deleteSync());
    await expectLater(
      scanSevenZip(bad),
      throwsA(
        isA<ArchiveFormatException>().having(
          (e) => e.message,
          'message',
          anyOf(contains('损坏'), contains('7z')),
        ),
      ),
    );
  });
}

/// 用我们自己的 ZipReader 读出 zip 里的文件名（避免依赖 archive 包）。
class ZipDecoderProbe {
  static Set<String> names(String path) {
    final r = ZipReader.open(path);
    try {
      return r.entries.where((e) => e.isFile).map((e) => e.name).toSet();
    } finally {
      r.close();
    }
  }
}