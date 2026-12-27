import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zip_squeezer/app.dart';
import 'package:zip_squeezer/core/formats.dart';
import 'package:zip_squeezer/state/app_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('最小体积门槛边界：等于门槛不跳过，关闭或负数不跳过', () {
    const mb = 1024 * 1024;
    expect(shouldSkipByMinSize(5 * mb - 1, 5 * mb), isTrue);
    expect(shouldSkipByMinSize(5 * mb, 5 * mb), isFalse);
    expect(shouldSkipByMinSize(5 * mb + 1, 5 * mb), isFalse);
    expect(shouldSkipByMinSize(1, 0), isFalse);
    expect(shouldSkipByMinSize(1, -100), isFalse);
  });

  test('最小体积门槛设置可持久化，非法负值归零', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final first = AppController(prefs)..loadSettings();
    expect(first.minSkipBytes, 0);

    first.setMinSkipBytes(3 * 1024 * 1024);
    expect(first.minSkipBytes, 3 * 1024 * 1024);
    expect(prefs.getInt('min_skip_bytes'), 3 * 1024 * 1024);

    final second = AppController(prefs)..loadSettings();
    expect(second.minSkipBytes, 3 * 1024 * 1024);

    second.setMinSkipBytes(-10);
    expect(second.minSkipBytes, 0);
    final third = AppController(prefs)..loadSettings();
    expect(third.minSkipBytes, 0);
  });

  testWidgets('设置页可选择最小体积门槛并自定义 KB 数值', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(2880, 1800);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final controller = AppController(prefs)..loadSettings();

    await tester.pumpWidget(ZipSqueezerApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();

    final row = find.text('小于指定大小不压缩');
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    expect(find.text('关闭'), findsWidgets);

    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.tap(find.text(formatBytes(5 * 1024 * 1024)).last);
    await tester.pumpAndSettle();
    expect(controller.minSkipBytes, 5 * 1024 * 1024);
    expect(find.text('小于 ${formatBytes(5 * 1024 * 1024)}'), findsOneWidget);

    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.tap(find.text('自定义…'));
    await tester.pumpAndSettle();
    // 默认 2 MB（MB 单位），切到 KB 后输入 800。
    await tester.tap(find.widgetWithText(ButtonSegment<bool>, 'KB'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '800');
    await tester.tap(find.widgetWithText(FilledButton, '确定'));
    await tester.pumpAndSettle();
    expect(controller.minSkipBytes, 800 * 1024);
    expect(find.text('小于 ${formatBytes(800 * 1024)}'), findsOneWidget);
  });
}
