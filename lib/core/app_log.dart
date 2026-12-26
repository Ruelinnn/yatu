/// 本机运行日志：记录时间、操作、输入/输出路径、错误信息与堆栈，出错时可溯源。
///
/// - 日志只写入本机应用数据目录下的 `logs/yatu.log`，不上传网络；
/// - 单个文件超过 1 MB 自动轮转，最多保留 3 个历史文件；
/// - 同时在内存里保留最近 500 条，文件不可写时设置页仍能看到本次运行的记录。
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

enum AppLogLevel {
  info('信息'),
  warn('警告'),
  error('错误');

  const AppLogLevel(this.label);

  final String label;
}

/// 一条日志记录。
class AppLogEntry {
  AppLogEntry({
    required this.time,
    required this.level,
    required this.scope,
    required this.message,
    this.data,
    this.error,
    this.stackTrace,
  });

  final DateTime time;
  final AppLogLevel level;

  /// 操作范围，例如「应用」「压缩」「预览」「界面」。
  final String scope;

  final String message;

  /// 关键上下文：输入路径、输出路径、设置、尺寸、耗时等。
  final Map<String, Object?>? data;

  final Object? error;
  final StackTrace? stackTrace;

  /// 转成可直接阅读和复制的一行/多行文本。
  String toLine() {
    final buffer = StringBuffer();
    buffer.write('${formatLogTime(time)} [${level.label}] [$scope] $message');
    final d = data;
    if (d != null && d.isNotEmpty) {
      buffer.write('\n  信息: ${d.entries.map((e) => '${e.key}=${_singleLine('${e.value}')}').join(' | ')}');
    }
    if (error != null) {
      final text = _singleLine('$error');
      final type = '${error.runtimeType}';
      final rendered = text.startsWith('$type:') ? text : '$type: $text';
      buffer.write('\n  异常: $rendered');
    }
    final st = stackTrace?.toString().trimRight();
    if (st != null && st.isNotEmpty) {
      buffer.write('\n  堆栈:');
      for (final line in st.split('\n')) {
        buffer.write('\n    ${line.trimRight()}');
      }
    }
    return buffer.toString();
  }

  static String _singleLine(String text) =>
      text.replaceAll('\r\n', ' ').replaceAll('\n', ' ').replaceAll('\r', ' ');
}

/// 本地日志入口。
abstract final class AppLog {
  /// 单个日志文件的上限（字节）。
  static const int maxFileBytes = 1024 * 1024;

  /// 历史日志文件保留数量：yatu.log.1 ~ yatu.log.3。
  static const int maxBackupFiles = 3;

  /// 内存里最多保留的条数。
  static const int maxMemoryEntries = 500;

  static Directory? _directory;
  static File? _file;
  static final List<AppLogEntry> _memory = [];
  static String? _lastWriteError;

  static String? get logDirectoryPath => _directory?.path;
  static String? get logFilePath => _file?.path;
  static String? get lastWriteError => _lastWriteError;
  static bool get isInitialized => _file != null;

  /// 当前平台是否能直接打开日志文件夹（桌面端）。
  static bool get canOpenFolder =>
      Platform.isWindows || Platform.isMacOS || Platform.isLinux;

  /// 初始化日志目录。不传 [directory] 时使用应用数据目录下的 `logs`。
  ///
  /// 初始化失败不会影响应用启动，只会退化为仅内存记录。
  static Future<void> init({Directory? directory}) async {
    try {
      final Directory dir;
      if (directory != null) {
        dir = directory;
      } else {
        final base = await getApplicationSupportDirectory();
        dir = Directory(p.join(base.path, 'logs'));
      }
      if (!dir.existsSync()) dir.createSync(recursive: true);
      _directory = dir;
      _file = File(p.join(dir.path, 'yatu.log'));
      _memory.clear();
      _lastWriteError = null;
      _rotateIfNeeded();
    } catch (e) {
      _lastWriteError = '初始化日志目录失败：$e';
      _directory = null;
      _file = null;
    }
  }

  static void info(
    String scope,
    String message, {
    Map<String, Object?>? data,
  }) {
    _add(AppLogLevel.info, scope, message, data: data);
  }

  static void warn(
    String scope,
    String message, {
    Object? error,
    StackTrace? stackTrace,
    Map<String, Object?>? data,
  }) {
    _add(AppLogLevel.warn, scope, message,
        data: data, error: error, stackTrace: stackTrace);
  }

  static void error(
    String scope,
    String message, {
    Object? error,
    StackTrace? stackTrace,
    Map<String, Object?>? data,
  }) {
    _add(AppLogLevel.error, scope, message,
        data: data, error: error, stackTrace: stackTrace);
  }

  /// 最近若干条日志（本次运行的内存记录）。
  static List<AppLogEntry> get recentEntries => List.unmodifiable(_memory);

  /// 读取日志文本；默认最多返回最近 [maxLines] 行，避免界面一次渲染过大。
  /// 文件里没有内容时退回到本次运行的内存记录。
  static String readText({int maxLines = 800}) {
    final buffer = StringBuffer();
    final dir = _directory;
    if (dir != null) {
      for (var i = maxBackupFiles; i >= 1; i--) {
        _appendFile(File(p.join(dir.path, 'yatu.log.$i')), buffer);
      }
      _appendFile(File(p.join(dir.path, 'yatu.log')), buffer);
    }
    var text = buffer.toString();
    if (text.trim().isEmpty) {
      text = _memory.map((e) => e.toLine()).join('\n');
    }
    text = text.trimRight();
    if (text.isEmpty || maxLines <= 0) return text;
    final lines = text.split('\n');
    if (lines.length <= maxLines) return text;
    return '…（仅显示最近 $maxLines 行，完整内容可在日志文件夹查看）\n'
        '${lines.sublist(lines.length - maxLines).join('\n')}';
  }

  /// 清空所有日志文件与内存记录。
  static void clear() {
    _memory.clear();
    final dir = _directory;
    if (dir == null || !dir.existsSync()) return;
    for (final name in <String>[
      'yatu.log',
      for (var i = 1; i <= maxBackupFiles; i++) 'yatu.log.$i',
    ]) {
      try {
        final f = File(p.join(dir.path, name));
        if (f.existsSync()) f.deleteSync();
      } catch (e) {
        _lastWriteError = '删除日志文件失败：$e';
      }
    }
  }

  /// 打开日志所在文件夹（仅桌面端）。打不开时返回 false。
  static Future<bool> openLogFolder() async {
    final dir = _directory;
    if (dir == null) return false;
    try {
      if (!dir.existsSync()) dir.createSync(recursive: true);
      if (Platform.isWindows) {
        await Process.start('explorer.exe', [dir.path],
            mode: ProcessStartMode.detached);
        return true;
      }
      if (Platform.isMacOS) {
        await Process.start('open', [dir.path]);
        return true;
      }
      if (Platform.isLinux) {
        await Process.start('xdg-open', [dir.path]);
        return true;
      }
    } catch (e) {
      _lastWriteError = '打开日志文件夹失败：$e';
    }
    return false;
  }

  static void _add(
    AppLogLevel level,
    String scope,
    String message, {
    Map<String, Object?>? data,
    Object? error,
    StackTrace? stackTrace,
  }) {
    final entry = AppLogEntry(
      time: DateTime.now(),
      level: level,
      scope: scope,
      message: message,
      data: data,
      error: error,
      stackTrace: stackTrace,
    );
    _memory.add(entry);
    if (_memory.length > maxMemoryEntries) {
      _memory.removeRange(0, _memory.length - maxMemoryEntries);
    }

    final f = _file;
    if (f == null) return;
    try {
      final dir = _directory;
      if (dir != null && !dir.existsSync()) dir.createSync(recursive: true);
      _rotateIfNeeded();
      f.writeAsStringSync('${entry.toLine()}\n', mode: FileMode.append, flush: true);
    } catch (e) {
      _lastWriteError = '写入日志失败：$e';
    }
  }

  static void _rotateIfNeeded() {
    final f = _file;
    final dir = _directory;
    if (f == null || dir == null) return;
    if (!f.existsSync() || f.lengthSync() <= maxFileBytes) return;
    try {
      final oldest = File(p.join(dir.path, 'yatu.log.$maxBackupFiles'));
      if (oldest.existsSync()) oldest.deleteSync();
      for (var i = maxBackupFiles - 1; i >= 1; i--) {
        final from = File(p.join(dir.path, 'yatu.log.$i'));
        if (from.existsSync()) {
          from.renameSync(p.join(dir.path, 'yatu.log.${i + 1}'));
        }
      }
      f.renameSync(p.join(dir.path, 'yatu.log.1'));
    } catch (e) {
      _lastWriteError = '轮转日志失败：$e';
    }
  }

  static void _appendFile(File file, StringBuffer buffer) {
    try {
      if (!file.existsSync()) return;
      final text = file.readAsStringSync();
      if (text.trim().isEmpty) return;
      if (buffer.isNotEmpty) buffer.write('\n');
      buffer.write(text);
    } catch (_) {
      // 单个历史文件读不出来时忽略，继续读取其余文件。
    }
  }
}

/// 日志里的时间格式：2026-12-26 15:04:05.123（本机时区）。
String formatLogTime(DateTime time) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${time.year.toString().padLeft(4, '0')}-${two(time.month)}-${two(time.day)} '
      '${two(time.hour)}:${two(time.minute)}:${two(time.second)}.'
      '${time.millisecond.toString().padLeft(3, '0')}';
}