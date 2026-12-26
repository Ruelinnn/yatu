import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/foundation.dart' show debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zip_squeezer/core/app_info.dart';
import 'package:zip_squeezer/app.dart';
import 'package:zip_squeezer/core/app_log.dart';
import 'package:zip_squeezer/core/models.dart';
import 'package:zip_squeezer/state/app_controller.dart';
import 'package:zip_squeezer/theme/app_theme.dart';
import 'package:zip_squeezer/ui/widgets/desktop.dart';

void main() {
  test('主题正文使用中文无衬线回退字体', () {
    final theme = buildLightTheme(null);
    expect(theme.textTheme.bodyMedium?.fontFamilyFallback, contains('Microsoft YaHei'));
    expect(theme.textTheme.titleLarge?.fontFamilyFallback, contains('Noto Sans CJK SC'));
    expect(theme.textTheme.bodyMedium?.height, 1.45);
  });

  testWidgets('手机尺寸下首页、设置页渲染与交互正常', (tester) async {
    // 模拟一台 360 x 780 逻辑像素的手机。
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final controller = AppController(prefs)..loadSettings();

    await tester.pumpWidget(ZipSqueezerApp(controller: controller));
    await tester.pumpAndSettle();

    // 首页基础元素：默认是“自动”目标，生效范围先不显示
    expect(find.text('压图'), findsOneWidget);
    expect(find.text('选择压缩包'), findsOneWidget);
    expect(find.text('自动'), findsWidgets);
    expect(find.text('5 MB'), findsOneWidget);
    expect(find.text('3 MB'), findsOneWidget);
    expect(controller.autoTarget, isTrue);
    expect(find.text('生效范围'), findsNothing);

    // 切到“阅读优化”：同样不需要选生效范围
    await tester.tap(find.text('阅读优化'));
    await tester.pumpAndSettle();
    expect(controller.readerOptimize, isTrue);
    expect(controller.autoTarget, isFalse);
    expect(find.text('生效范围'), findsNothing);
    // 选了阅读优化后，固定档位（5 MB / 3 MB / 1 MB…）不能再显示为选中
    expect(
      tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '5 MB')).selected,
      isFalse,
    );
    expect(
      tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '1 MB')).selected,
      isFalse,
    );
    expect(
      tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '阅读优化')).selected,
      isTrue,
    );

    // 再切回自动
    await tester.tap(find.widgetWithText(ChoiceChip, '自动'));
    await tester.pumpAndSettle();
    expect(controller.autoTarget, isTrue);
    expect(controller.readerOptimize, isFalse);

    // 切换目标大小（手动档位）后退出自动模式并显示生效范围
    await tester.tap(find.text('3 MB'));
    await tester.pumpAndSettle();
    expect(controller.targetBytes, 3 * 1024 * 1024);
    expect(controller.autoTarget, isFalse);
    await tester.scrollUntilVisible(find.text('生效范围'), 120);
    await tester.pumpAndSettle();
    expect(find.text('生效范围'), findsOneWidget);

    // 再切回自动
    await tester.tap(find.widgetWithText(ChoiceChip, '自动'));
    await tester.pumpAndSettle();
    expect(controller.autoTarget, isTrue);
    expect(prefs.getBool('auto_target'), isTrue);
    await tester.tap(find.text('3 MB'));
    await tester.pumpAndSettle();

    // 切换生效范围（新增内容类型后位置下移，先滚到可见）
    await tester.scrollUntilVisible(find.text('整个压缩包'), 150);
    await tester.pumpAndSettle();
    await tester.tap(find.text('整个压缩包'));
    await tester.pumpAndSettle();
    expect(controller.sizeMode, SizeMode.totalArchive);

    // 自定义目标大小对话框
    await tester.tap(find.text('自定义'));
    await tester.pumpAndSettle();
    expect(find.text('自定义目标大小'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '700');
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(controller.targetBytes, 700 * 1024);
    expect(find.text('自定义 · 700 KB'), findsOneWidget);

    // 高级选项展开（先滚到可见位置）
    await tester.scrollUntilVisible(find.text('高级选项'), 150);
    await tester.pumpAndSettle();
    await tester.tap(find.text('高级选项'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('PNG'), 150);
    await tester.pumpAndSettle();
    expect(find.text('输出格式'), findsOneWidget);
    expect(find.text('最大长边'), findsOneWidget);
    await tester.tap(find.text('PNG'));
    await tester.pumpAndSettle();
    expect(controller.format, OutputFormat.png);

    // 首页新增内容类型后，开始按钮在首屏下方，滚到底部可见
    await tester.scrollUntilVisible(find.text('开始压缩'), 200);
    await tester.pumpAndSettle();
    expect(find.text('开始压缩'), findsOneWidget);

    // 切到设置页
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('设置'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('主题模式'), findsOneWidget);
    expect(find.text('动态取色（Material You）'), findsOneWidget);

    // 切深色模式
    await tester.tap(find.text('深色'));
    await tester.pumpAndSettle();
    expect(controller.themeMode, ThemeMode.dark);

    // 关闭动态取色
    await tester.tap(find.text('动态取色（Material You）'));
    await tester.pumpAndSettle();
    expect(controller.dynamicColor, isFalse);

    // 设置写入了本地存储
    expect(prefs.getString('theme_mode'), 'dark');
    expect(prefs.getBool('dynamic_color'), false);
    expect(prefs.getInt('target_bytes'), 700 * 1024);
    expect(prefs.getString('output_format'), 'png');
  });

  testWidgets('小屏手机 320×640：首页与设置页无溢出', (tester) async {
    tester.view.physicalSize = const Size(640, 1280);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final controller = AppController(prefs)..loadSettings();

    await tester.pumpWidget(ZipSqueezerApp(controller: controller));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('选择压缩包'), findsOneWidget);

    // 切到设置页同样不溢出
    await tester.tap(
      find.descendant(of: find.byType(NavigationBar), matching: find.text('设置')),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('外观设置'), findsOneWidget);
  });

  testWidgets('平板 800×1200：底部导航 + 单列内容，无溢出', (tester) async {
    tester.view.physicalSize = const Size(1600, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final controller = AppController(prefs)..loadSettings();

    await tester.pumpWidget(ZipSqueezerApp(controller: controller));
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.text('压缩目标'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('电脑宽屏：侧边栏 + 两栏布局，不显示手机底部导航', (tester) async {
    // 模拟 1440 x 900 的电脑窗口。
    tester.view.physicalSize = const Size(2880, 1800);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final controller = AppController(prefs)..loadSettings();

    await tester.pumpWidget(ZipSqueezerApp(controller: controller));
    await tester.pumpAndSettle();

    // 手机底部导航不出现，换成左侧边栏
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.text('漫画压缩'), findsOneWidget);
    expect(find.text('版本 $kAppVersion（$kAppBuildNumber）'), findsOneWidget);
    // 首页左右两栏都在
    expect(find.text('选择压缩包'), findsOneWidget);
    expect(find.text('压缩目标'), findsOneWidget);
    expect(find.text('开始压缩'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 切到设置页：两栏内容都渲染，没有溢出
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    expect(find.text('主题模式'), findsOneWidget);
    expect(find.text('动态取色（Material You）'), findsOneWidget);
    expect(find.text('默认压缩选项'), findsOneWidget);
    expect(find.text('怎么选'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('电脑端主题收紧圆角与按钮尺寸，手机端保持原样', () {
    final desktop = buildLightTheme(null, desktop: true);
    final mobile = buildLightTheme(null);

    expect(isDesktopTargetPlatform(TargetPlatform.windows), isTrue);
    expect(isDesktopTargetPlatform(TargetPlatform.macOS), isTrue);
    expect(isDesktopTargetPlatform(TargetPlatform.linux), isTrue);
    expect(isDesktopTargetPlatform(TargetPlatform.android), isFalse);

    expect(desktop.visualDensity, VisualDensity.compact);
    expect(desktop.appBarTheme.toolbarHeight, 52);
    expect(desktop.filledButtonTheme.style?.minimumSize?.resolve({}),
        const Size(96, 42));
    expect(desktop.outlinedButtonTheme.style?.minimumSize?.resolve({}),
        const Size(96, 40));
    // 手机端仍是大胶囊 / 整行按钮。
    expect(mobile.filledButtonTheme.style?.minimumSize?.resolve({}),
        const Size(double.infinity, 54));
    expect(mobile.outlinedButtonTheme.style?.minimumSize?.resolve({}),
        const Size(double.infinity, 50));

    final desktopCard = desktop.cardTheme.shape as RoundedRectangleBorder;
    final mobileCard = mobile.cardTheme.shape as RoundedRectangleBorder;
    expect(desktopCard.borderRadius, BorderRadius.circular(12));
    expect(mobileCard.borderRadius, BorderRadius.circular(AppRadius.lg));
  });

  test('电脑端滚动行为禁用鼠标拖拽，滚轮与触控板不受影响', () {
    const behavior = DesktopScrollBehavior();
    expect(behavior.dragDevices.contains(PointerDeviceKind.mouse), isFalse);
    expect(behavior.dragDevices.contains(PointerDeviceKind.touch), isFalse);
    expect(behavior.dragDevices.contains(PointerDeviceKind.trackpad), isTrue);
  });

  testWidgets('电脑 1440×900：设置页有日志入口，可打开运行日志追溯错误', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(2880, 1800);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    final temp = Directory.systemTemp.createTempSync('yatu_widget_log_');
    addTearDown(() {
      AppLog.clear();
      try {
        temp.deleteSync(recursive: true);
      } catch (_) {}
    });
    await AppLog.init(directory: temp);
    AppLog.error(
      '压缩',
      '测试错误记录',
      error: StateError('坏包'),
      data: const {'输入': 'bad.zip'},
    );

    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final controller = AppController(prefs)..loadSettings();

    await tester.pumpWidget(ZipSqueezerApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    expect(find.text('运行日志'), findsOneWidget);
    expect(find.text('查看运行日志'), findsOneWidget);

    await tester.ensureVisible(find.text('查看运行日志'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('查看运行日志'));
    await tester.pumpAndSettle();

    expect(find.text('运行日志'), findsOneWidget);
    final logWidget =
        tester.widget<SelectableText>(find.byKey(const Key('log_text')));
    expect(logWidget.data, contains('测试错误记录'));
    expect(logWidget.data, contains('StateError: Bad state: 坏包'));
    expect(logWidget.data, contains('信息: 输入=bad.zip'));
    expect(tester.takeException(), isNull);
  });
}
