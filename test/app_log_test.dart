import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:zip_squeezer/core/app_log.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('yatu_log_test_');
    final dir = Directory(p.join(tempDir.path, 'logs'));
    await AppLog.init(directory: dir);
  });

  tearDown(() {
    AppLog.clear();
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('日志写入包含时间、级别、范围、上下文、异常与堆栈，可读回', () {
    final stack = StackTrace.current;
    AppLog.info('压缩', '开始处理压缩包：示例.zip', data: {
      '输入': r'D:\示例.zip',
      '输出': r'D:\示例_compressed.zip',
    });
    AppLog.warn('压缩', '输出校验未通过', data: {'原因': '大小不符'});
    AppLog.error(
      '压缩',
      '压缩包处理失败：坏包.zip',
      error: FormatException('不是有效的 zip'),
      stackTrace: stack,
      data: const {'输入': 'bad.zip'},
    );

    final path = AppLog.logFilePath!;
    expect(path, p.join(tempDir.path, 'logs', 'yatu.log'));
    expect(File(path).existsSync(), isTrue);

    final text = AppLog.readText();
    expect(text, contains('[信息] [压缩] 开始处理压缩包：示例.zip'));
    expect(text, contains(r'信息: 输入=D:\示例.zip | 输出=D:\示例_compressed.zip'));
    expect(text, contains('[警告] [压缩] 输出校验未通过'));
    expect(text, contains('信息: 原因=大小不符'));
    expect(text, contains('[错误] [压缩] 压缩包处理失败：坏包.zip'));
    expect(text, contains('异常: FormatException: 不是有效的 zip'));
    expect(text, contains('堆栈:'));
    expect(text, contains('信息: 输入=bad.zip'));
    expect(
      RegExp(r'^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{3} \[信息\]', multiLine: true)
          .hasMatch(text),
      isTrue,
    );
    expect(AppLog.recentEntries.length, 3);
    expect(AppLog.lastWriteError, isNull);
  });

  test('日志超过上限自动轮转，旧内容保存在 yatu.log.1', () async {
    final dir = Directory(p.join(tempDir.path, 'logs'));
    final current = File(p.join(dir.path, 'yatu.log'));
    // 预置一个超过 1 MB 的日志文件，再写一条触发轮转。
    current.writeAsStringSync('old-line\n' * 140000);
    AppLog.info('测试', '轮转后的新记录');

    final backup = File(p.join(dir.path, 'yatu.log.1'));
    expect(backup.existsSync(), isTrue);
    expect(backup.lengthSync(), greaterThan(AppLog.maxFileBytes));
    expect(current.lengthSync(), lessThan(AppLog.maxFileBytes));
    expect(current.readAsStringSync(), contains('轮转后的新记录'));

    final combined = AppLog.readText();
    expect(combined.indexOf('old-line'), greaterThanOrEqualTo(0));
    expect(combined.indexOf('轮转后的新记录'),
        greaterThan(combined.indexOf('old-line')));
  });

  test('日志目录不可用时不影响运行，记录保留在内存中', () async {
    final blocker = File(p.join(tempDir.path, 'blocker'))..writeAsStringSync('x');
    await AppLog.init(directory: Directory(blocker.path));

    expect(AppLog.isInitialized, isFalse);
    expect(AppLog.lastWriteError, contains('初始化日志目录失败'));
    AppLog.info('应用', '仍然可以记录内存日志');
    expect(AppLog.readText(), contains('仍然可以记录内存日志'));
    expect(AppLog.recentEntries.last.message, '仍然可以记录内存日志');
  });

  test('清空日志会删除文件并清掉内存记录', () {
    AppLog.info('测试', '将被清空');
    expect(AppLog.readText(), isNotEmpty);

    AppLog.clear();

    expect(AppLog.readText(), isEmpty);
    expect(AppLog.recentEntries, isEmpty);
    expect(File(AppLog.logFilePath!).existsSync(), isFalse);
  });

  test('readText 只保留最近若干行并给出提示', () {
    AppLog.info('测试', '第一行');
    AppLog.info('测试', '第二行');
    AppLog.info('测试', '第三行');
    final text = AppLog.readText(maxLines: 2);
    expect(text, contains('仅显示最近 2 行'));
    expect(text, isNot(contains('第一行')));
    expect(text, contains('第二行'));
    expect(text, contains('第三行'));
  });

  test('时间格式固定为 年-月-日 时:分:秒.毫秒', () {
    final t = DateTime(2026, 1, 2, 3, 4, 5, 6);
    expect(formatLogTime(t), '2026-01-02 03:04:05.006');
  });
}