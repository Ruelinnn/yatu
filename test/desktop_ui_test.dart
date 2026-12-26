import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zip_squeezer/core/preview_sampler.dart';
import 'package:zip_squeezer/state/app_controller.dart';
import 'package:zip_squeezer/theme/app_theme.dart';
import 'package:zip_squeezer/ui/pre_preview_screen.dart';

void main() {
  testWidgets('电脑 1440×900 压缩前预览：不用 PageView 滑动，用列表/按钮/键盘换图', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(2880, 1800);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    final temp = Directory.systemTemp.createTempSync('yatu_preview_test_');
    addTearDown(() {
      try {
        temp.deleteSync(recursive: true);
      } catch (_) {}
    });
    // 1×1 透明 PNG，足够让 Image.file 正常解码。
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    );
    final img1 = File('${temp.path}/a.png')..writeAsBytesSync(png);
    final img2 = File('${temp.path}/b.png')..writeAsBytesSync(png);

    PreviewItem makeItem(String name, File file, int w, int h) => PreviewItem(
          name: name,
          originalPath: file.path,
          compressedPath: file.path,
          originalBytes: png.length,
          compressedBytes: png.length,
          originalWidth: w,
          originalHeight: h,
          width: w,
          height: h,
          format: 'png',
          quality: 80,
        );
    final report = PreviewReport(
      items: [
        makeItem('1.png', img1, 1200, 1600),
        makeItem('2.png', img2, 800, 600),
      ],
      imageCount: 10,
      archiveSize: 1000000,
      estimatedOutputBytes: 600000,
      failedCount: 0,
      tempDir: temp.path,
    );

    SharedPreferences.setMockInitialValues({});
    final controller = AppController(await SharedPreferences.getInstance());
    final item = SelectedArchive(
      path: '${temp.path}/sample.zip',
      name: 'sample.zip',
      size: 1000000,
    );

    await tester.pumpWidget(MaterialApp(
      theme: buildLightTheme(null, desktop: true),
      home: PrePreviewScreen(
        controller: controller,
        item: item,
        previewLoader: (_) async => report,
      ),
    ));
    await tester.pumpAndSettle();

    // 电脑端不能出现左右滑动换图和手机手势提示。
    expect(find.byType(PageView), findsNothing);
    expect(find.textContaining('左右滑动'), findsNothing);
    expect(find.textContaining('双指缩放'), findsNothing);
    expect(find.text('滚轮缩放 · 按住鼠标拖动平移'), findsOneWidget);
    expect(find.text('抽样图片'), findsOneWidget);
    expect(find.text('第 1 / 2 张'), findsOneWidget);
    expect(find.byTooltip('上一张（←）'), findsOneWidget);
    expect(find.byTooltip('下一张（→）'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 用“下一张”按钮换图。
    await tester.tap(find.byTooltip('下一张（→）'));
    await tester.pumpAndSettle();
    expect(find.text('第 2 / 2 张'), findsOneWidget);

    // 用右侧抽样列表切回第一张。
    await tester.tap(find.text('1.png'));
    await tester.pumpAndSettle();
    expect(find.text('第 1 / 2 张'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}