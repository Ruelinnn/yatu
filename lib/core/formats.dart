/// 文件名、大小等通用小工具。
library;

import 'dart:io';

/// 可重新编码压缩的图片扩展名。
///
/// 不含 gif（动图只取首帧会丢失动画，按原样保留）。
const Set<String> kCompressibleImageExtensions = {
  '.jpg',
  '.jpeg',
  '.png',
  '.webp',
  '.bmp',
  '.tif',
  '.tiff',
};

/// 支持的压缩包扩展名。cbz 本质就是 zip，只是漫画图包习惯用这个后缀。
const Set<String> kArchiveExtensions = {'.zip', '.cbz'};

/// 7z 系扩展名（.cb7 是漫画图包用 7z 压缩的后缀）：会先转成 zip 再处理。
const Set<String> kSevenZipExtensions = {'.7z', '.cb7'};

/// 文件选择器允许选择的扩展名（不带点），与 [isSupportedArchive] 保持一致。
const List<String> kPickableArchiveExtensions = ['zip', 'cbz', '7z', 'cb7'];

const Set<String> kJpegExtensions = {'.jpg', '.jpeg'};

String extensionOf(String path) {
  final slash = path.lastIndexOf('/');
  final backslash = path.lastIndexOf(r'\');
  final dot = path.lastIndexOf('.');
  final start = slash > backslash ? slash : backslash;
  if (dot <= start) return '';
  return path.substring(dot).toLowerCase();
}

/// 取路径最后一段（同时兼容 / 和 \）。
String baseNameOf(String path) {
  final slash = path.lastIndexOf('/');
  final backslash = path.lastIndexOf(r'\');
  final start = slash > backslash ? slash : backslash;
  return path.substring(start + 1);
}

/// 去掉扩展名的文件名。
String stemOf(String path) {
  final name = baseNameOf(path);
  final dot = name.lastIndexOf('.');
  return dot <= 0 ? name : name.substring(0, dot);
}

/// 把文件名的扩展名换成 [newExt]（不含点）；扩展名本来就对就原样返回。
String replaceExtension(String path, String newExt) {
  final current = extensionOf(path);
  if (current == '.$newExt' || (newExt == 'jpg' && current == '.jpeg')) {
    return path;
  }
  final dot = path.lastIndexOf('.');
  final slash = path.lastIndexOf('/');
  final start = dot > slash ? dot : path.length;
  return '${path.substring(0, start)}.$newExt';
}

/// 图片是否值得压缩。
/// 跳过 macOS 打包残留的 `__MACOSX/` 与 `._xxx` 资源文件。
bool isCompressibleImageName(String name) {
  final base = baseNameOf(name);
  if (base.startsWith('._')) return false;
  if (name.startsWith('__MACOSX/') || name.contains('/__MACOSX/')) return false;
  return kCompressibleImageExtensions.contains(extensionOf(base));
}

/// 把文件系统异常转换为用户可读的中文提示，不暴露底层错误文本。
String friendlyFileError(Object e, {String fallback = '操作失败，请重试'}) {
  if (e is FileSystemException) {
    final code = e.osError?.errorCode;
    final detail = '${e.message} ${e.osError?.message ?? ''}'.toLowerCase();
    if (code == 28 ||
        code == 39 ||
        code == 112 ||
        detail.contains('no space') ||
        detail.contains('disk full') ||
        detail.contains('空间不足')) {
      return '存储空间不足，请清理空间或调大压缩目标后重试';
    }
    if (code == 13 ||
        code == 5 ||
        code == 1 ||
        detail.contains('permission denied') ||
        detail.contains('access is denied')) {
      return '没有写入权限，请检查输出目录权限或更换输出位置';
    }
    if (code == 32 ||
        code == 33 ||
        detail.contains('being used') ||
        detail.contains('being processed') ||
        detail.contains('另一个程序')) {
      return '文件正被其他程序占用，请关闭相关程序后重试';
    }
    if (code == 2 || detail.contains('no such file') || detail.contains('cannot find')) {
      return '找不到文件或目录，可能已被移动或删除';
    }
    return fallback;
  }
  return fallback;
}

bool isSupportedArchive(String path) =>
    kArchiveExtensions.contains(extensionOf(path)) ||
    kSevenZipExtensions.contains(extensionOf(path));

/// 把用户输入的数字 + 单位（MB / KB）换算成字节。
int? parseTargetBytes(String raw, {required bool mega}) {
  final value = double.tryParse(raw.trim().replaceAll(',', '.'));
  if (value == null || value <= 0 || !value.isFinite) return null;
  final bytes = mega ? value * 1024 * 1024 : value * 1024;
  if (bytes < 1024 || bytes > 4 * 1024 * 1024 * 1024) return null;
  return bytes.round();
}

/// 是否因为“小于最小体积门槛”而跳过（不压缩）。
/// [minSkipBytes] 小于等于 0 表示关闭门槛；大小恰好等于门槛时不跳过。
bool shouldSkipByMinSize(int sizeBytes, int minSkipBytes) =>
    minSkipBytes > 0 && sizeBytes < minSkipBytes;

/// 人类可读的大小：12.4 MB / 860 KB / 512 B。
String formatBytes(int bytes, {int decimals = 1}) {
  if (bytes < 0) return '0 B';
  if (bytes < 1024) return '$bytes B';
  const units = ['KB', 'MB', 'GB', 'TB'];
  var value = bytes / 1024;
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final digits = value >= 100 ? 0 : decimals;
  return '${value.toStringAsFixed(digits)} ${units[unit]}';
}

/// 时长文案：约 20 秒 / 约 1 分 30 秒 / 约 1 小时 5 分。
String formatDuration(Duration d) {
  final seconds = d.inSeconds;
  if (seconds < 5) return '几秒';
  if (seconds < 60) return '约 $seconds 秒';
  final minutes = seconds ~/ 60;
  if (minutes < 60) {
    final rest = seconds % 60;
    return rest == 0 ? '约 $minutes 分钟' : '约 $minutes 分 $rest 秒';
  }
  final hours = minutes ~/ 60;
  final restMin = minutes % 60;
  return restMin == 0 ? '约 $hours 小时' : '约 $hours 小时 $restMin 分';
}

/// 把字节数写成最简的目标大小文案：5 MB / 800 KB。
String formatTargetLabel(int bytes) {
  const mb = 1024 * 1024;
  const kb = 1024;
  if (bytes % mb == 0) return '${bytes ~/ mb} MB';
  if (bytes >= mb) {
    final v = bytes / mb;
    return '${v.toStringAsFixed(v == v.roundToDouble() ? 0 : 1)} MB';
  }
  if (bytes % kb == 0) return '${bytes ~/ kb} KB';
  return formatBytes(bytes);
}