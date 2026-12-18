import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zip_squeezer/app.dart';
import 'package:zip_squeezer/core/models.dart';
import 'package:zip_squeezer/state/app_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('EXIF 默认关闭，选择普通照片预设不会自动开启', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final controller = AppController(prefs)..loadSettings();
    expect(controller.keepExif, isFalse);
    controller.setContentPreset(ContentPreset.photo);
    expect(controller.keepExif, isFalse);
    final options = controller.options;
    expect(options.keepExif, isFalse);
    expect(options.keepExifGps, isFalse);
    expect(options.keepExifOther, isFalse);
  });

  test('旧版本自动写入的 keep_exif=true 不再沿用', () async {
    SharedPreferences.setMockInitialValues({
      'content_preset': 'photo',
      'keep_exif': true,
    });
    final prefs = await SharedPreferences.getInstance();
    final controller = AppController(prefs)..loadSettings();
    expect(controller.keepExif, isFalse);
    expect(controller.keepExifGps, isFalse);
  });

  test('EXIF 细分选项与年份筛选可持久化并在关闭总开关后失效', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final first = AppController(prefs)..loadSettings();
    first.setKeepExif(true);
    first.setKeepExifTime(false);
    first.setKeepExifCamera(true);
    first.setKeepExifGps(true);
    first.setKeepExifOther(true);
    first.setKeepExifYear(2025);

    final second = AppController(prefs)..loadSettings();
    expect(second.keepExif, isTrue);
    expect(second.keepExifTime, isFalse);
    expect(second.keepExifCamera, isTrue);
    expect(second.keepExifGps, isTrue);
    expect(second.keepExifOther, isTrue);
    expect(second.keepExifYear, 2025);
    expect(second.options.keepExifYear, 2025);
    expect(second.options.keepExifGps, isTrue);
    expect(prefs.getInt('keep_exif_year'), 2025);

    // 恢复“不限年份”
    second.setKeepExifYear(null);
    expect(second.keepExifYear, isNull);
    expect(prefs.getInt('keep_exif_year'), 0);

    // 关闭总开关后，即使细分项仍为 true，压缩参数也不保留任何 EXIF
    second.setKeepExif(false);
    expect(second.options.keepExif, isFalse);
    expect(second.options.keepExif, isFalse);
    expect(second.options.keepExifGps, isTrue);
  });

  testWidgets('设置页可打开 EXIF 总开关并显示细分选项与年份入口', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final controller = AppController(prefs)..loadSettings();
    await tester.pumpWidget(ZipSqueezerApp(controller: controller));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(NavigationBar), matching: find.text('设置')),
    );
    await tester.pumpAndSettle();

    final master = find.text('保留 EXIF 信息');
    await tester.scrollUntilVisible(master, 200);
    await tester.pumpAndSettle();
    expect(find.text('保留拍摄时间'), findsNothing);
    expect(find.text('保留 GPS 定位'), findsNothing);

    await tester.tap(master);
    await tester.pumpAndSettle();
    expect(controller.keepExif, isTrue);
    expect(prefs.getBool('keep_exif_enabled'), isTrue);
    expect(find.text('保留拍摄时间'), findsOneWidget);
    expect(find.text('保留相机参数'), findsOneWidget);
    expect(find.text('保留 GPS 定位'), findsOneWidget);
    expect(find.text('保留其他扩展信息'), findsOneWidget);

    final yearTile = find.text('按拍摄年份筛选');
    await tester.scrollUntilVisible(yearTile, 150);
    await tester.pumpAndSettle();
    await tester.tap(yearTile);
    await tester.pumpAndSettle();
    expect(find.text('按拍摄年份筛选 EXIF'), findsWidgets);
    expect(find.text('不限年份'), findsWidgets);
    expect(find.textContaining('年'), findsWidgets);
  });
}
