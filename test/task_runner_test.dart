import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:zip_squeezer/core/archive_processor.dart';
import 'package:zip_squeezer/core/models.dart';
import 'package:zip_squeezer/services/task_runner.dart';

/// 生成一张有渐变 + 噪点的 JPEG（q95 时体积较大，方便验证“压到目标以内”）。
Uint8List makeTestJpeg(int width, int height) {
  final image = img.Image(width: width, height: height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final r = ((x * 255) ~/ width + (y % 7) * 20) % 256;
      final g = ((y * 255) ~/ height + (x % 5) * 30) % 256;
      final b = ((x + y) * 3 + (x * y) % 17) % 256;
      image.setPixelRgb(x, y, r, g, b);
    }
  }
  return img.encodeJpg(image, quality: 95);
}

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('zip_squeezer_runner_');
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  String writeArchive() {
    final archive = Archive()
      ..add(ArchiveFile.bytes('a/001.jpg', makeTestJpeg(600, 450)))
      ..add(ArchiveFile.bytes('a/002.jpg', makeTestJpeg(500, 400)))
      ..add(ArchiveFile.string('a/info.txt', 'hi'));
    final path = '${tempDir.path}/comic.cbz';
    File(path).writeAsBytesSync(
      ZipEncoder().encodeBytes(archive, level: DeflateLevel.bestCompression),
    );
    return path;
  }

  test('TaskRunner 在后台 Isolate 完成压缩并持续回报进度', () async {
    final source = writeArchive();
    final output = '${tempDir.path}/out/comic_compressed.cbz';
    final progress = <TaskProgress>[];

    final handle = TaskRunner.run(
      ArchiveJob(
        sourcePath: source,
        outputPath: output,
        options: const CompressionOptions(targetBytes: 90 * 1024),
      ),
      onProgress: progress.add,
    );
    final result = await handle.future;

    expect(result.outputPath, output);
    expect(result.images.length, 2);
    expect(result.failedCount, 0);
    expect(result.outputSize, File(output).lengthSync());
    expect(result.outputSize, lessThan(result.originalSize));
    for (final image in result.images) {
      expect(image.compressedBytes, lessThanOrEqualTo(90 * 1024));
    }
    // 进度：从读取 → 压缩 → 写入 → 完成，最后一定是 100%。
    expect(progress, isNotEmpty);
    expect(progress.first.stage, '读取压缩包');
    expect(progress.any((p) => p.stage == '压缩图片'), isTrue);
    expect(progress.any((p) => p.stage == '写入压缩包'), isTrue);
    expect(progress.last.stage, '完成');
    expect(progress.last.fraction, 1.0);
    // 进度单调不减。
    for (var i = 1; i < progress.length; i++) {
      expect(progress[i].fraction, greaterThanOrEqualTo(progress[i - 1].fraction));
    }
  });

  test('TaskRunner 取消后以 TaskCancelledException 结束且不产生输出', () async {
    final source = writeArchive();
    final output = '${tempDir.path}/out/cancelled.cbz';

    final handle = TaskRunner.run(
      ArchiveJob(
        sourcePath: source,
        outputPath: output,
        options: const CompressionOptions(targetBytes: 90 * 1024),
      ),
      onProgress: (_) {},
    );
    handle.cancel();

    await expectLater(handle.future, throwsA(isA<TaskCancelledException>()));
    expect(File(output).existsSync(), isFalse);
  });

  test('TaskRunner.scan 与 readEntries 在后台正常返回', () async {
    final source = writeArchive();
    final summary = await TaskRunner.scan(source);
    expect(summary.imageCount, 2);
    expect(summary.otherFileCount, 1);

    final pair = await TaskRunner.readEntries(source, 'a/001.jpg');
    expect(pair.original, isNotNull);
    expect(img.decodeJpg(pair.original!), isNotNull);
    expect(pair.compressed, isNull);
  });

  test('损坏的压缩包通过 Isolate 返回友好的错误信息', () async {
    final fake = '${tempDir.path}/fake.cbz';
    File(fake).writeAsStringSync('not a zip');

    await expectLater(
      TaskRunner.scan(fake),
      throwsA(isA<ArchiveFormatException>()),
    );

    final handle = TaskRunner.run(
      ArchiveJob(
        sourcePath: fake,
        outputPath: '${tempDir.path}/fake_out.cbz',
        options: const CompressionOptions(targetBytes: 1024 * 1024),
      ),
      onProgress: (_) {},
    );
    await expectLater(handle.future, throwsA(isA<ArchiveFormatException>()));
  });
}