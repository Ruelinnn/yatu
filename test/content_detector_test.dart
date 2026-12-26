import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zip_squeezer/core/archive_processor.dart';
import 'package:zip_squeezer/core/content_detector.dart';
import 'package:zip_squeezer/core/models.dart';
import 'package:zip_squeezer/core/zip_io.dart';
import 'package:zip_squeezer/state/app_controller.dart';

Uint8List _portrait(int w, int h) {
  final im = img.Image(width: w, height: h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      im.setPixelRgb(x, y, (x * 3) % 255, (y * 5) % 255, 120);
    }
  }
  return img.encodeJpg(im, quality: 70);
}

ArchiveSummary _summary(ArchiveContentKind kind) => ArchiveSummary(
      imageCount: 10,
      totalImageBytes: 1000,
      otherFileCount: 0,
      otherBytes: 0,
      fileSize: 1000,
      detectedContent: kind,
      detectionReason: '测试',
    );

void main() {
  group('ContentDetector 规则', () {
    test('CBZ 扩展名直接识别为漫画', () {
      final d = ContentDetector.detect(archiveName: '某作品.cbz');
      expect(d.kind, ArchiveContentKind.comic);
    });

    test('original/ 与 第1话 目录结构识别为漫画', () {
      final d = ContentDetector.detect(
        archiveName: '作品.zip',
        entryNames: ['作品/original/第1话/0001.jpg'],
      );
      expect(d.kind, ArchiveContentKind.comic);
    });

    test('禁漫汉化组等文件名识别为漫画', () {
      final d = ContentDetector.detect(
        archiveName: '[禁漫汉化组](C108)[作者]作品[中国翻译].zip',
      );
      expect(d.kind, ArchiveContentKind.comic);
    });

    test('[21P1V] 等图集文件名识别为照片集', () {
      final d = ContentDetector.detect(
        archiveName: '布丁大法 - 肉包子 [21P1V]_图片.zip',
      );
      expect(d.kind, ArchiveContentKind.photo);
    });

    test('横竖混排的抽样尺寸识别为照片集', () {
      final d = ContentDetector.detect(
        archiveName: '未知.zip',
        sampleDimensions: [(1280, 1919), (1280, 854), (1280, 854)],
      );
      expect(d.kind, ArchiveContentKind.photo);
    });

    test('高分辨率竖图识别为照片集', () {
      final d = ContentDetector.detect(
        archiveName: '未知.zip',
        sampleDimensions: [(2160, 3240), (2160, 1439)],
      );
      expect(d.kind, ArchiveContentKind.photo);
    });

    test('统一竖版的 1280×1790 页面识别为漫画', () {
      final d = ContentDetector.detect(
        archiveName: '未知.zip',
        sampleDimensions: [(1280, 1790), (1280, 1790), (560, 420)],
      );
      expect(d.kind, ArchiveContentKind.comic);
    });

    test('线索不足时返回未知，避免误改用户预设', () {
      final d = ContentDetector.detect(
        archiveName: '未知.zip',
        imageCount: 10,
        totalImageBytes: 10 * 300 * 1024,
      );
      expect(d.kind, ArchiveContentKind.unknown);
    });
  });

  group('扫描时自动识别', () {
    late Directory dir;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('yatu_detect_');
    });

    tearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    test('扁平目录的模糊包按前几张图片尺寸识别竖版漫画', () {
      final path = '${dir.path}/未知包.zip';
      final writer = ZipWriter.create(path);
      for (var i = 0; i < 3; i++) {
        writer.addStored('00${i + 1}.jpg', _portrait(90, 140));
      }
      writer.finish();
      final summary = scanArchive(path);
      expect(summary.detectedContent, ArchiveContentKind.comic);
      expect(summary.detectionReason, contains('竖版'));
    });

    test('横竖混排的模糊包识别为照片集', () {
      final path = '${dir.path}/未知图包.zip';
      final writer = ZipWriter.create(path);
      writer.addStored('001.jpg', _portrait(90, 140));
      writer.addStored('002.jpg', _portrait(140, 90));
      writer.addStored('003.jpg', _portrait(140, 90));
      writer.finish();
      final summary = scanArchive(path);
      expect(summary.detectedContent, ArchiveContentKind.photo);
      expect(summary.detectionReason, contains('横竖混排'));
    });
  });

  group('控制器按压缩包选择生效选项', () {
    test('选普通照片时，识别为漫画的包自动改用漫画浏览优化', () async {
      SharedPreferences.setMockInitialValues({});
      final controller = AppController(await SharedPreferences.getInstance());
      controller.setContentPreset(ContentPreset.photo);

      final comic = SelectedArchive(path: '/tmp/a.cbz', name: 'a.cbz', size: 1)
        ..summary = _summary(ArchiveContentKind.comic);
      final effComic = controller.effectiveOptionsFor(comic);
      expect(effComic.preset, ContentPreset.comic);
      expect(effComic.comicBrowseOptimize, isTrue);

      final photo = SelectedArchive(path: '/tmp/b.zip', name: 'b.zip', size: 1)
        ..summary = _summary(ArchiveContentKind.photo);
      final effPhoto = controller.effectiveOptionsFor(photo);
      expect(effPhoto.preset, ContentPreset.photo);
      expect(effPhoto.comicBrowseOptimize, isFalse);
    });

    test('识别未知时保留用户当前预设', () async {
      SharedPreferences.setMockInitialValues({});
      final controller = AppController(await SharedPreferences.getInstance());
      controller.setContentPreset(ContentPreset.general);
      final item = SelectedArchive(path: '/tmp/c.zip', name: 'c.zip', size: 1)
        ..summary = _summary(ArchiveContentKind.unknown);
      final eff = controller.effectiveOptionsFor(item);
      expect(eff.preset, ContentPreset.general);
      expect(eff.comicBrowseOptimize, isFalse);
    });

    test('阅读优化优先级最高，不被自动识别覆盖', () async {
      SharedPreferences.setMockInitialValues({});
      final controller = AppController(await SharedPreferences.getInstance());
      controller.setContentPreset(ContentPreset.photo);
      controller.setReaderOptimize(true);
      final item = SelectedArchive(path: '/tmp/d.cbz', name: 'd.cbz', size: 1)
        ..summary = _summary(ArchiveContentKind.comic);
      final eff = controller.effectiveOptionsFor(item);
      expect(eff.readerOptimize, isTrue);
      expect(eff.preset, ContentPreset.photo);
      expect(eff.comicBrowseOptimize, isFalse);
    });
  });
}