// ignore_for_file: invalid_use_of_visible_for_testing_member
// 生成 README 截图：由当前源码在 Flutter 测试引擎中真实渲染（非 AI 生成界面图）。
// 运行方式：flutter test --update-goldens tool/screenshot_capture_test.dart
// 说明：文件选择/压缩过程/结果页使用固定演示数据（FixtureController），不代表真实压缩产物。
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zip_squeezer/app.dart';
import 'package:zip_squeezer/core/models.dart';
import 'package:zip_squeezer/state/app_controller.dart';
import 'package:zip_squeezer/theme/app_theme.dart';
import 'package:zip_squeezer/ui/main_shell.dart';
import 'package:zip_squeezer/ui/task_screen.dart';

class FixtureController extends AppController {
  FixtureController(super.prefs, {
    this.fixtureSelected = const [],
    this.fixtureStatus = TaskStatus.idle,
    this.fixtureProgress,
    this.fixtureResults = const [],
    this.fixtureFraction = 0,
    this.fixtureJobCount = 0,
    this.fixtureJobIndex = 0,
    this.fixtureJobName,
  });

  final List<SelectedArchive> fixtureSelected;
  final TaskStatus fixtureStatus;
  final TaskProgress? fixtureProgress;
  final List<ArchiveResult> fixtureResults;
  final double fixtureFraction;
  final int fixtureJobCount;
  final int fixtureJobIndex;
  final String? fixtureJobName;

  @override
  List<SelectedArchive> get selected => fixtureSelected;
  @override
  bool get scanning => false;
  @override
  bool get canStart => false;
  @override
  int get readyCount => fixtureSelected.where((s) => s.ready).length;
  @override
  TaskStatus get status => fixtureStatus;
  @override
  TaskProgress? get progress => fixtureProgress;
  @override
  int get currentJobIndex => fixtureJobIndex;
  @override
  int get jobCount => fixtureJobCount;
  @override
  String? get currentJobName => fixtureJobName;
  @override
  double get overallFraction => fixtureFraction;
  @override
  Duration? get currentEta => null;
  @override
  bool get cancelRequested => false;
  @override
  List<ArchiveResult> get results => fixtureResults;
  @override
  List<String> get jobErrors => const [];
  @override
  int get deletableOriginalCount => fixtureResults.length;
  @override
  int get totalOriginalBytes => fixtureResults.fold(0, (s, r) => s + r.originalSize);
  @override
  int get totalOutputBytes => fixtureResults.fold(0, (s, r) => s + r.outputSize);
  @override
  int get totalSavedBytes => totalOriginalBytes - totalOutputBytes;
  @override
  double get totalSavedRatio =>
      totalOriginalBytes <= 0 ? 0 : totalSavedBytes / totalOriginalBytes;
}

/// 字体路径从 Flutter SDK 根目录推导，不写死本机绝对路径。
/// 环境变量 `YATU_SCREENSHOT_FONT_DIR` 可覆盖 Roboto/MaterialIcons 所在目录。
Future<void> loadFallbackFonts() async {
  final env = Platform.environment;
  final materialDir = env['YATU_SCREENSHOT_FONT_DIR'] ??
      (env['FLUTTER_ROOT'] != null
          ? '${env['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts'
          : null);
  Future<void> load(String family, List<String> paths) async {
    final existing = paths.where((p) => File(p).existsSync()).toList();
    if (existing.isEmpty) return;
    final loader = FontLoader(family);
    for (final path in existing) {
      loader.addFont(Future.value(ByteData.view(File(path).readAsBytesSync().buffer)));
    }
    await loader.load();
  }

  final cjk = '/usr/share/fonts/truetype/droid/DroidSansFallbackFull.ttf';
  final symbols = '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf';
  if (materialDir == null) return;
  await load('Roboto', [
    '$materialDir/Roboto-Regular.ttf',
    cjk,
    symbols,
  ]);
  await load('MaterialIcons', ['$materialDir/MaterialIcons-Regular.otf']);
  // 测试环境未指定字体族时默认使用 Ahem（方块占位字体），覆盖为可显示中英文的字体。
  await load('Ahem', ['$materialDir/Roboto-Regular.ttf', cjk, symbols]);
  for (final family in const [
    'Microsoft YaHei',
    'PingFang SC',
    'Noto Sans CJK SC',
    'Noto Sans SC',
    'sans-serif',
  ]) {
    await load(family, [cjk, symbols]);
  }
}

/// 截图环境的按钮 styleFrom 会覆盖主题字体回退，这里补上中文字体回退（真机由系统字体处理）。
ThemeData screenshotTheme(ThemeData base) {
  TextStyle? withFallback(TextStyle? s) => s?.copyWith(fontFamilyFallback: kSansFallback);
  final outlined = base.outlinedButtonTheme.style;
  final text = base.textButtonTheme.style;
  final filled = base.filledButtonTheme.style;
  return base.copyWith(
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: outlined?.copyWith(
        textStyle: WidgetStateProperty.resolveWith((states) =>
            withFallback(outlined.textStyle?.resolve(states))),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: text?.copyWith(
        textStyle: WidgetStateProperty.resolveWith((states) =>
            withFallback(text.textStyle?.resolve(states))),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: filled?.copyWith(
        textStyle: WidgetStateProperty.resolveWith((states) =>
            withFallback(filled.textStyle?.resolve(states))),
      ),
    ),
  );
}

Future<void> capture(WidgetTester tester, GlobalKey key, String name) async {
  await tester.runAsync(() async {
    final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 3.0);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    File('docs/screenshots/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(loadFallbackFonts);

  Future<AppController> baseController() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    return AppController(prefs)..loadSettings();
  }

  testWidgets('01 首页', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    final c = await baseController();
    await tester.pumpWidget(RepaintBoundary(key: key, child: ZipSqueezerApp(controller: c)));
    await tester.pumpAndSettle();
    await capture(tester, key, '01-home');
  });

  testWidgets('02 压缩包选择', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final c = FixtureController(
      prefs,
      fixtureSelected: [
        SelectedArchive(path: '/storage/漫画合集_01.cbz', name: '漫画合集_01.cbz', size: 52428800)
          ..summary = const ArchiveSummary(imageCount: 86, totalImageBytes: 94371840, otherFileCount: 2, otherBytes: 4096, fileSize: 52428800),
        SelectedArchive(path: '/storage/旅行照片.zip', name: '旅行照片.zip', size: 18874368)
          ..summary = const ArchiveSummary(imageCount: 42, totalImageBytes: 31457280, otherFileCount: 0, otherBytes: 0, fileSize: 18874368),
        SelectedArchive(path: '/storage/扫描件合集.cbz', name: '扫描件合集.cbz', size: 31457280)
          ..summary = const ArchiveSummary(imageCount: 31, totalImageBytes: 52428800, otherFileCount: 1, otherBytes: 1024, fileSize: 31457280),
      ],
    )..loadSettings();
    await tester.pumpWidget(RepaintBoundary(
      key: key,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: screenshotTheme(buildLightTheme(null)),
        home: MainShell(controller: c),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('漫画合集_01.cbz'), 200);
    await tester.pumpAndSettle();
    await capture(tester, key, '02-selection');
  });

  testWidgets('03 压缩目标设置', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    final c = await baseController();
    await tester.pumpWidget(RepaintBoundary(key: key, child: ZipSqueezerApp(controller: c)));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('普通漫画'), 200);
    await tester.pumpAndSettle();
    await capture(tester, key, '03-target-settings');
  });

  testWidgets('04 压缩过程', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final c = FixtureController(
      prefs,
      fixtureStatus: TaskStatus.running,
      fixtureProgress: const TaskProgress(
        stage: '压缩图片', finished: 36, total: 86,
        currentName: '第 037 页.jpg', fraction: 0.42,
      ),
      fixtureFraction: 0.42,
      fixtureJobCount: 2,
      fixtureJobIndex: 0,
      fixtureJobName: '漫画合集_01.cbz',
    );
    await tester.pumpWidget(RepaintBoundary(
      key: key,
      child: MaterialApp(debugShowCheckedModeBanner: false, theme: screenshotTheme(buildLightTheme(null)), home: TaskScreen(controller: c)),
    ));
    await tester.pumpAndSettle();
    await capture(tester, key, '04-progress');
  });

  testWidgets('05 压缩结果', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final images = List.generate(6, (i) => ImageResult(
      name: '第${(i + 1).toString().padLeft(3, '0')}页.jpg',
      originalBytes: 980000 - i * 50000,
      compressedBytes: 420000 - i * 20000,
      outputFormat: 'jpeg',
      width: 1600, height: 2400, originalWidth: 2400, originalHeight: 3600, quality: 85,
    ));
    final result = ArchiveResult(
      sourcePath: '/storage/漫画合集_01.cbz',
      outputPath: '/storage/漫画合集_01_compressed.cbz',
      originalSize: 50960794,
      outputSize: 32715571,
      images: images,
      targetBytes: 5242880,
      sizeMode: SizeMode.perImage,
      elapsedMs: 18200,
      keptFileCount: 2,
      autoTarget: true,
      reachedTarget: true,
    );
    final c = FixtureController(
      prefs,
      fixtureStatus: TaskStatus.done,
      fixtureResults: [result],
      fixtureFraction: 1,
      fixtureJobCount: 1,
      fixtureJobName: '漫画合集_01.cbz',
    );
    await tester.pumpWidget(RepaintBoundary(
      key: key,
      child: MaterialApp(debugShowCheckedModeBanner: false, theme: screenshotTheme(buildLightTheme(null)), home: TaskScreen(controller: c)),
    ));
    await tester.pumpAndSettle();
    await capture(tester, key, '05-result');
  });

  testWidgets('06 设置页面 EXIF', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    final c = await baseController();
    c.setKeepExif(true);
    await tester.pumpWidget(RepaintBoundary(key: key, child: ZipSqueezerApp(controller: c)));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('设置')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('保留 EXIF 信息'), 200);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 140));
    await tester.pumpAndSettle();
    await capture(tester, key, '06-settings-exif');
  });
}
