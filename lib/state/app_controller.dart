/// 全局状态：外观设置、压缩选项、已选压缩包、批量任务进度与结果。
library;

import 'dart:async';
import 'dart:convert' show utf8;
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/app_log.dart';
import '../core/archive_processor.dart';
import '../core/formats.dart';
import '../core/models.dart';
import '../core/preview_sampler.dart';
import '../core/sevenz_io.dart';
import '../core/zip_io.dart' show verifyZipArchiveDetailed;
import '../services/downloads_saver.dart';
import '../services/task_runner.dart';

/// 首页预置的目标大小（字节）。
const List<int> kPresetTargets = [
  5 * 1024 * 1024,
  3 * 1024 * 1024,
  2 * 1024 * 1024,
  1 * 1024 * 1024,
];

/// 可选的最大长边；null 表示“自动”（由压缩模式决定）。
const List<int?> kMaxLongEdgeOptions = [null, 4096, 2560, 1920];

/// 输出的压缩包格式。
enum OutputArchive {
  /// 跟随原文件（zip → zip、cbz → cbz；7z / cb7 转为 zip）。
  follow,

  /// 一律输出 .zip。
  zip,

  /// 一律输出 .cbz（与 zip 内容相同，漫画阅读软件识别度更高）。
  cbz,
}

enum TaskStatus { idle, running, done, error, cancelled }

/// 已选中的一个压缩包。
class SelectedArchive {
  SelectedArchive({
    required this.path,
    required this.name,
    required this.size,
    this.docUri,
  });

  final String path;
  final String name;
  final int size;

  /// 安卓：原始文件的系统文档 URI（用于写回原文件夹、删除原压缩包）；其他平台为 null。
  final String? docUri;

  /// 是否是 7z / cb7（要先解成临时 zip 再走原有流程）。
  late final bool is7z = isSevenZipPath(path);

  /// 7z 解出来的临时 zip 路径（zip/cbz 输入为 null）。
  String? zipPath;

  /// 正在把 7z 解成 zip。
  bool converting = false;

  /// 扫描得到的统计信息（可能为空）。
  ArchiveSummary? summary;

  /// 扫描失败原因（没有图片 / 损坏等）。
  String? error;

  bool get ready => summary != null && error == null;

  /// 自动识别出的内容类型（未扫描时为未知）。
  ArchiveContentKind get detectedContent =>
      summary?.detectedContent ?? ArchiveContentKind.unknown;

  /// 自动识别原因（用于界面和日志）。
  String get detectionReason => summary?.detectionReason ?? '';
}

class AppController extends ChangeNotifier {
  AppController(this._prefs);

  final SharedPreferences _prefs;

  // ------------------------------------------------------------------ 外观

  ThemeMode _themeMode = ThemeMode.system;
  bool _dynamicColor = true;

  ThemeMode get themeMode => _themeMode;
  bool get dynamicColor => _dynamicColor;

  void setThemeMode(ThemeMode mode) {
    if (_themeMode == mode) return;
    _themeMode = mode;
    _prefs.setString('theme_mode', mode.name);
    notifyListeners();
  }

  void setDynamicColor(bool enabled) {
    if (_dynamicColor == enabled) return;
    _dynamicColor = enabled;
    _prefs.setBool('dynamic_color', enabled);
    notifyListeners();
  }

  // ------------------------------------------------------------ 压缩选项

  bool _autoTarget = true;
  bool _readerOptimize = false;
  int _targetBytes = kPresetTargets.first;
  SizeMode _sizeMode = SizeMode.perImage;
  OutputFormat _format = OutputFormat.auto;
  ContentPreset _contentPreset = ContentPreset.general;
  bool _keepExif = false;
  bool _keepExifTime = true;
  bool _keepExifCamera = true;
  bool _keepExifGps = false;
  bool _keepExifOther = false;
  int? _keepExifYear;
  int? _maxLongEdge;
  bool _outputSameFolder = true;
  OutputArchive _outputArchive = OutputArchive.follow;

  /// 整包体积小于该值（字节）时跳过不压缩；0 表示关闭（默认关闭）。
  int _minSkipBytes = 0;

  /// 是否处于“自动目标”模式（默认开启）：按清晰度标准自动压，不必手选 MB 数。
  bool get autoTarget => _autoTarget;

  /// 是否处于“阅读优化”模式。
  bool get readerOptimize => _readerOptimize;
  int get targetBytes => _targetBytes;
  SizeMode get sizeMode => _sizeMode;
  OutputFormat get format => _format;
  ContentPreset get contentPreset => _contentPreset;
  bool get keepExif => _keepExif;
  bool get keepExifTime => _keepExifTime;
  bool get keepExifCamera => _keepExifCamera;
  bool get keepExifGps => _keepExifGps;
  bool get keepExifOther => _keepExifOther;
  int? get keepExifYear => _keepExifYear;
  int? get maxLongEdge => _maxLongEdge;

  /// 是否把结果输出到原压缩包所在文件夹（默认开）。
  bool get outputSameFolder => _outputSameFolder;

  /// 输出的压缩包格式（跟随原文件 / zip / cbz）。
  OutputArchive get outputArchive => _outputArchive;

  /// 小于该体积的压缩包不压缩（字节）；0 表示关闭门槛。
  int get minSkipBytes => _minSkipBytes;

  void setMinSkipBytes(int bytes) {
    final v = bytes > 0 ? bytes : 0;
    if (_minSkipBytes == v) return;
    _minSkipBytes = v;
    _prefs.setInt('min_skip_bytes', v);
    AppLog.info('设置', v == 0 ? '关闭最小体积门槛' : '开启最小体积门槛', data: {
      '门槛字节': v,
      '门槛大小': formatBytes(v),
    });
    notifyListeners();
  }

  /// 这个已选压缩包是否因为小于最小体积门槛而跳过。
  bool isBelowMinSize(SelectedArchive item) =>
      shouldSkipByMinSize(item.size, _minSkipBytes);

  bool _readyToCompress(SelectedArchive item) =>
      item.ready && !isBelowMinSize(item);

  void setOutputArchive(OutputArchive value) {
    if (_outputArchive == value) return;
    _outputArchive = value;
    _prefs.setString('output_archive', value.name);
    notifyListeners();
  }

  void setOutputSameFolder(bool enabled) {
    if (_outputSameFolder == enabled) return;
    _outputSameFolder = enabled;
    _prefs.setBool('output_same_folder', enabled);
    notifyListeners();
  }

  /// 当前目标大小是否属于预置档位（否则显示为“自定义”）。
  bool get isCustomTarget =>
      !_autoTarget &&
      !_readerOptimize &&
      !kPresetTargets.contains(_targetBytes);

  CompressionOptions get options => CompressionOptions(
        targetBytes: _targetBytes,
        sizeMode: _sizeMode,
        format: _format,
        preset: _contentPreset,
        keepExif: _keepExif,
        keepExifTime: _keepExifTime,
        keepExifCamera: _keepExifCamera,
        keepExifGps: _keepExifGps,
        keepExifOther: _keepExifOther,
        keepExifYear: _keepExifYear,
        maxLongEdge: _maxLongEdge,
        autoTarget: _autoTarget,
        readerOptimize: _readerOptimize,
      );

  /// 按这个压缩包的实际内容解析最终生效的选项：
  /// - 用户显式选了「普通漫画」：始终按漫画浏览优化处理；
  /// - 用户选了「普通照片」或「通用」，但扫描识别出它是漫画：自动改用漫画预设，
  ///   并开启漫画浏览优化（基线 4:2:0、长边 1600），不会把旧 4:4:4 漫画原样直通；
  /// - 已开启「阅读优化」时保持原样（本身就是统一 4:2:0 的浏览优化）；
  /// - 识别为照片或未知时，完全保留用户当前设置。
  CompressionOptions effectiveOptionsFor(SelectedArchive item) {
    final base = options;
    if (base.readerOptimize) return base;
    if (base.preset == ContentPreset.comic) {
      return base.copyWith(comicBrowseOptimize: true);
    }
    if (item.detectedContent == ArchiveContentKind.comic) {
      return base.copyWith(
        preset: ContentPreset.comic,
        comicBrowseOptimize: true,
      );
    }
    return base;
  }

  /// 运行日志里的设置快照。
  Map<String, Object?> _logOptions({SelectedArchive? item}) {
    final effective = item == null ? null : effectiveOptionsFor(item);
    final preset = effective?.preset ?? _contentPreset;
    final kind = item?.detectedContent;
    return <String, Object?>{
      '模式': effective?.readerOptimize == true
          ? '阅读优化'
          : (_autoTarget ? '自动' : '指定大小'),
      '目标字节': _targetBytes,
      '生效范围': _sizeMode.name,
      '内容类型': preset.name,
      if (effective != null && effective.comicBrowseOptimize) '漫画浏览优化': true,
      if (kind != null)
        '自动识别': switch (kind) {
          ArchiveContentKind.comic => '漫画（${item!.detectionReason}）',
          ArchiveContentKind.photo => '照片集（${item!.detectionReason}）',
          ArchiveContentKind.unknown => '未确定（${item!.detectionReason}）',
        },
      '输出格式': _format.name,
      '保留EXIF': _keepExif,
      '最大长边': _maxLongEdge ?? '自动',
      '压缩包格式': _outputArchive.name,
      '输出到原文件夹': _outputSameFolder,
    };
  }

  /// 记录单个压缩包失败：输入、输出、当前设置、原因、异常对象和堆栈。
  void _logJobFailure(
    SelectedArchive item,
    String reason, {
    Object? error,
    StackTrace? stackTrace,
    String? zipSource,
    String? outputPath,
    String? phase,
  }) {
    AppLog.error(
      '压缩',
      phase ?? '压缩包处理失败：${item.name}',
      error: error,
      stackTrace: stackTrace,
      data: {
        '输入': item.path,
        if (zipSource != null && zipSource != item.path) '临时zip': zipSource,
        '输出': ?outputPath,
        '文件大小': item.size,
        '是否7z': item.is7z,
        '原因': reason,
        ..._logOptions(item: item),
      },
    );
  }

  void setAutoTarget(bool enabled) {
    if (_autoTarget == enabled && !_readerOptimize) return;
    _autoTarget = enabled;
    _readerOptimize = false;
    _prefs.setBool('auto_target', enabled);
    _prefs.setBool('reader_optimize', false);
    notifyListeners();
  }

  /// 阅读优化：只做“打开更快”的规范化，不追求体积更小。
  void setReaderOptimize(bool enabled) {
    if (_readerOptimize == enabled) return;
    _readerOptimize = enabled;
    if (enabled) _autoTarget = false;
    _prefs.setBool('reader_optimize', enabled);
    _prefs.setBool('auto_target', _autoTarget);
    notifyListeners();
  }

  /// 选择固定的目标大小（同时退出自动 / 阅读优化模式）。
  void setTargetBytes(int bytes) {
    if (_targetBytes == bytes && !_autoTarget && !_readerOptimize) return;
    _targetBytes = bytes;
    _autoTarget = false;
    _readerOptimize = false;
    _prefs.setInt('target_bytes', bytes);
    _prefs.setBool('auto_target', false);
    _prefs.setBool('reader_optimize', false);
    notifyListeners();
  }

  void setSizeMode(SizeMode mode) {
    if (_sizeMode == mode) return;
    _sizeMode = mode;
    _prefs.setString('size_mode', mode.name);
    notifyListeners();
  }

  void setFormat(OutputFormat format) {
    if (_format == format) return;
    _format = format;
    _prefs.setString('output_format', format.name);
    notifyListeners();
  }

  void setContentPreset(ContentPreset preset) {
    if (_contentPreset == preset) return;
    _contentPreset = preset;
    _prefs.setString('content_preset', preset.name);
    // 预设只影响清晰度与缩放策略，不得自动开启 EXIF 保留；是否保留由用户明确选择。
    notifyListeners();
  }

  void setKeepExif(bool enabled) {
    if (_keepExif == enabled) return;
    _keepExif = enabled;
    _prefs.setBool('keep_exif_enabled', enabled);
    notifyListeners();
  }

  void setKeepExifTime(bool enabled) {
    if (_keepExifTime == enabled) return;
    _keepExifTime = enabled;
    _prefs.setBool('keep_exif_time', enabled);
    notifyListeners();
  }

  void setKeepExifCamera(bool enabled) {
    if (_keepExifCamera == enabled) return;
    _keepExifCamera = enabled;
    _prefs.setBool('keep_exif_camera', enabled);
    notifyListeners();
  }

  void setKeepExifGps(bool enabled) {
    if (_keepExifGps == enabled) return;
    _keepExifGps = enabled;
    _prefs.setBool('keep_exif_gps', enabled);
    notifyListeners();
  }

  void setKeepExifOther(bool enabled) {
    if (_keepExifOther == enabled) return;
    _keepExifOther = enabled;
    _prefs.setBool('keep_exif_other', enabled);
    notifyListeners();
  }

  void setKeepExifYear(int? year) {
    if (_keepExifYear == year) return;
    _keepExifYear = year;
    _prefs.setInt('keep_exif_year', year ?? 0);
    notifyListeners();
  }

  void setMaxLongEdge(int? edge) {
    if (_maxLongEdge == edge) return;
    _maxLongEdge = edge;
    _prefs.setInt('max_long_edge', edge ?? 0);
    notifyListeners();
  }

  // ------------------------------------------------------------ 已选压缩包

  final List<SelectedArchive> _selected = [];
  bool _scanning = false;

  List<SelectedArchive> get selected => List.unmodifiable(_selected);
  bool get scanning => _scanning;

  /// 至少有一个可处理且未被最小体积门槛跳过的压缩包。
  bool get canStart =>
      _status != TaskStatus.running && _selected.any(_readyToCompress);

  /// 本次实际会压缩的压缩包数量（不含因小于门槛跳过的）。
  int get readyCount => _selected.where(_readyToCompress).length;

  /// 已就绪但小于最小体积门槛、本次将跳过的压缩包数量。
  int get skippedByMinSizeCount =>
      _selected.where((s) => s.ready && isBelowMinSize(s)).length;

  // ------------------------------------------------------------ 批量任务

  TaskStatus _status = TaskStatus.idle;
  TaskProgress? _progress;
  int _currentJobIndex = 0;
  int _jobCount = 0;
  String? _currentJobName;
  double _overallFraction = 0;
  final List<ArchiveResult> _results = [];
  final Set<String> _deletedOriginals = {};

  /// 原压缩包是否已经被删除（结果页用来切换按钮文案）。
  bool isOriginalDeleted(ArchiveResult r) =>
      _deletedOriginals.contains(r.sourcePath);

  /// 结果里还有多少个原压缩包尚未删除。
  int get deletableOriginalCount =>
      _results.where((r) => !_deletedOriginals.contains(r.sourcePath)).length;

  /// 删除这批压缩包对应的原文件，返回成功删除的数量。
  ///
  /// - 桌面端：直接删源文件；
  /// - 安卓：用选择文件时拿到的可写文档 URI 删除（原文件在“下载”等公共目录，需要系统授权）。
  Future<int> deleteOriginals() async {
    if (_status == TaskStatus.running) return 0;
    var deleted = 0;
    _deleteErrors.clear();
    for (final r in List<ArchiveResult>.from(_results)) {
      if (_deletedOriginals.contains(r.sourcePath)) continue;
      // 删原文件前先确认输出压缩包是完整可读的：不存在、大小不对、
      // 或任一图片条目 CRC 校验失败，都禁止删除原文件（宁可让用户手动删）。
      final verifyError = _verifyOutputBeforeDelete(r);
      if (verifyError != null) {
        _deleteErrors.add('${baseNameOf(r.sourcePath)}：$verifyError，已保留原文件');
        AppLog.warn('压缩', '删除原压缩包前校验未通过，已保留原文件', data: {
          '原文件': r.sourcePath,
          '输出': r.outputPath,
          '原因': verifyError,
        });
        continue;
      }
      var ok = false;
      if (Platform.isAndroid) {
        String? uri;
        for (final s in _selected) {
          if (s.path == r.sourcePath) {
            uri = s.docUri;
            break;
          }
        }
        if (uri != null) {
          ok = await AndroidDocs.deleteDocuments([uri]) > 0;
        }
      } else {
        try {
          final f = File(r.sourcePath);
          if (f.existsSync()) {
            f.deleteSync();
            ok = true;
          }
        } catch (e, st) {
          ok = false;
          AppLog.warn('压缩', '删除原压缩包失败', error: e, stackTrace: st, data: {
            '原文件': r.sourcePath,
            '输出': r.outputPath,
          });
        }
      }
      if (ok) {
        _deletedOriginals.add(r.sourcePath);
        deleted++;
        AppLog.info('压缩', '已删除原压缩包', data: {'原文件': r.sourcePath});
      } else {
        AppLog.warn('压缩', '原压缩包未被删除', data: {
          '原文件': r.sourcePath,
          '平台': Platform.operatingSystem,
        });
      }
    }
    notifyListeners();
    return deleted;
  }

  final List<String> _deleteErrors = [];

  /// 上一次删除原文件时被拦下来的原因（输出校验失败等）。
  List<String> get deleteErrors => List.unmodifiable(_deleteErrors);

  /// 删除原文件前的输出完整性检查；通过返回 null，否则返回原因。
  String? _verifyOutputBeforeDelete(ArchiveResult r) {
    try {
      final out = File(r.outputPath);
      if (!out.existsSync()) return '输出文件不存在';
      if (out.lengthSync() != r.outputSize) return '输出文件大小与记录不符';
      final expectedFiles = r.images.length + r.keptFileCount;
      final verify =
          verifyZipArchiveDetailed(r.outputPath, expectedFileCount: expectedFiles);
      if (!verify.ok) {
        return '输出压缩包校验失败（${verify.problems.join('；')}）';
      }
      // 压缩算法不支持校验的附件在结果里已经单独披露过；
      // 若输出里出现了任务记录里没提到过的未校验条目，仍然拦下不删原文件。
      if (verify.unverifiedNames.isNotEmpty &&
          verify.unverifiedNames.length > r.keptUnverifiedCount) {
        return '输出压缩包有 ${verify.unverifiedNames.length} 个条目无法校验完整性';
      }
      return null;
    } catch (e, st) {
      AppLog.warn('压缩', '删除前校验输出压缩包出错', error: e, stackTrace: st, data: {
        '输出': r.outputPath,
        '原文件': r.sourcePath,
      });
      return '输出校验出错（$e）';
    }
  }

  final List<String> _jobErrors = [];
  String? _errorMessage;
  TaskHandle? _handle;
  bool _cancelRequested = false;
  DateTime? _jobStartedAt;

  /// 用户是否已经点了取消（界面用来显示“正在停止”）。
  bool get cancelRequested => _cancelRequested;

  TaskStatus get status => _status;
  TaskProgress? get progress => _progress;
  int get currentJobIndex => _currentJobIndex;
  int get jobCount => _jobCount;
  String? get currentJobName => _currentJobName;
  double get overallFraction => _overallFraction;

  /// 当前压缩包的粗略剩余时间估计（按已处理比例线性外推）。
  Duration? get currentEta {
    final p = _progress;
    final started = _jobStartedAt;
    if (p == null || started == null) return null;
    if (p.fraction <= 0.08 || p.fraction >= 1) return null;
    final elapsed = DateTime.now().difference(started);
    if (elapsed.inSeconds < 2) return null;
    final remaining = elapsed * ((1 - p.fraction) / p.fraction);
    return remaining;
  }

  List<ArchiveResult> get results => List.unmodifiable(_results);
  List<String> get jobErrors => List.unmodifiable(_jobErrors);
  String? get errorMessage => _errorMessage;

  /// 本批任务的汇总。
  int get totalOriginalBytes =>
      _results.fold(0, (sum, r) => sum + r.originalSize);
  int get totalOutputBytes => _results.fold(0, (sum, r) => sum + r.outputSize);
  int get totalSavedBytes => totalOriginalBytes - totalOutputBytes;
  double get totalSavedRatio => totalOriginalBytes <= 0
      ? 0
      : (totalOriginalBytes - totalOutputBytes) / totalOriginalBytes;

  // ------------------------------------------------------------ 初始化

  /// 从本地存储恢复设置。
  void loadSettings() {
    final theme = _prefs.getString('theme_mode');
    _themeMode = switch (theme) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    _dynamicColor = _prefs.getBool('dynamic_color') ?? true;
    _readerOptimize = _prefs.getBool('reader_optimize') ?? false;
    _autoTarget =
        (_prefs.getBool('auto_target') ?? true) && !_readerOptimize;
    _targetBytes = _prefs.getInt('target_bytes') ?? kPresetTargets.first;
    _sizeMode = switch (_prefs.getString('size_mode')) {
      'totalArchive' => SizeMode.totalArchive,
      _ => SizeMode.perImage,
    };
    _format = switch (_prefs.getString('output_format')) {
      'jpeg' => OutputFormat.jpeg,
      'png' => OutputFormat.png,
      _ => OutputFormat.auto,
    };
    _contentPreset = switch (_prefs.getString('content_preset')) {
      'photo' => ContentPreset.photo,
      'comic' => ContentPreset.comic,
      _ => ContentPreset.general,
    };
    // 使用新的设置键：旧版本“普通照片自动开启”的状态不再沿用，所有用户默认关闭 EXIF。
    _keepExif = _prefs.getBool('keep_exif_enabled') ?? false;
    _keepExifTime = _prefs.getBool('keep_exif_time') ?? true;
    _keepExifCamera = _prefs.getBool('keep_exif_camera') ?? true;
    _keepExifGps = _prefs.getBool('keep_exif_gps') ?? false;
    _keepExifOther = _prefs.getBool('keep_exif_other') ?? false;
    final savedExifYear = _prefs.getInt('keep_exif_year') ?? 0;
    _keepExifYear = savedExifYear > 0 ? savedExifYear : null;
    final edge = _prefs.getInt('max_long_edge') ?? 0;
    _maxLongEdge = edge > 0 ? edge : null;
    _outputSameFolder = _prefs.getBool('output_same_folder') ?? true;
    final savedMinSkip = _prefs.getInt('min_skip_bytes') ?? 0;
    _minSkipBytes = savedMinSkip > 0 ? savedMinSkip : 0;
    _outputArchive = switch (_prefs.getString('output_archive')) {
      'zip' => OutputArchive.zip,
      'cbz' => OutputArchive.cbz,
      _ => OutputArchive.follow,
    };
    // 启动时顺便清理上次会话遗留的临时文件（仅限 App 自身缓存目录）。
    unawaited(_cleanupStaleTempOnStart());
  }

  /// 启动时清理过期的临时缓存：7z 解出来的临时 zip、压缩前预览的临时图。
  /// 此时尚未选择文件且没有任务在运行，清理不会影响正在使用的文件。
  Future<void> _cleanupStaleTempOnStart() async {
    if (_status == TaskStatus.running) return;
    try {
      final tmp = await getTemporaryDirectory();
      for (final name in const ['7z_cache', 'preview_cache']) {
        final dir = Directory(p.join(tmp.path, name));
        if (dir.existsSync()) {
          try {
            dir.deleteSync(recursive: true);
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  // ------------------------------------------------------------ 选择压缩包

  String? _pickNotice;

  /// 选择压缩包后给用户的提示（比如“为什么没加进来”）；没有提示时为 null。
  String? get pickNotice => _pickNotice;

  void clearPickNotice() {
    if (_pickNotice == null) return;
    _pickNotice = null;
    notifyListeners();
  }

  Future<void> pickArchives() async {
    if (_status == TaskStatus.running) return;
    var added = 0;
    final skippedNames = <String>[];
    if (Platform.isAndroid) {
      // 安卓：用系统选择器选包，同时拿到原始文件的文档 URI（写回原文件夹、删原包都要用）。
      final outcome = await AndroidDocs.pickArchives();
      final picked = outcome.files;
      if (picked.isEmpty) {
        // 选择结果为空时保留系统返回的原因，供界面提示。
        _pickNotice = outcome.message;
        notifyListeners();
        return;
      }
      for (final doc in picked) {
        if (!isSupportedArchive(doc.path)) {
          skippedNames.add('「${doc.name}」不是 .zip / .cbz / .7z / .cb7 文件');
          continue;
        }
        if (_selected.any((s) => s.docUri == doc.uri || s.path == doc.path)) {
          skippedNames.add('「${doc.name}」已经在列表里了');
          continue;
        }
        var size = doc.size;
        if (size == 0) {
          try {
            size = await File(doc.path).length();
          } catch (e, st) {
            AppLog.warn('选择文件', '读取压缩包大小失败，已跳过：${doc.name}',
                error: e, stackTrace: st, data: {'路径': doc.path});
            continue;
          }
        }
        _selected.add(SelectedArchive(
          path: doc.path,
          name: doc.name,
          size: size,
          docUri: doc.uri,
        ));
        AppLog.info('选择文件', '已加入压缩包：${doc.name}', data: {
          '路径': doc.path,
          '大小': size,
          '文档URI': doc.uri,
        });
        added++;
      }
      final extra = <String>[
        if (outcome.message != null) outcome.message!,
        ...skippedNames,
      ];
      _pickNotice = extra.isEmpty ? null : extra.join('；');
    } else {
      final List<PlatformFile> files;
      try {
        files = await FilePicker.pickFiles(
          dialogTitle: '选择压缩包（可多选）',
          type: FileType.custom,
          allowedExtensions: kPickableArchiveExtensions,
        );
      } catch (e, st) {
        _errorMessage = '无法打开文件选择器，请重试';
        AppLog.error('选择文件', '无法打开文件选择器', error: e, stackTrace: st);
        notifyListeners();
        return;
      }
      if (files.isEmpty) return;
      for (final file in files) {
        final path = file.path;
        if (path == null || !isSupportedArchive(path)) {
          skippedNames.add('「${file.name}」不是 .zip / .cbz / .7z / .cb7 文件');
          continue;
        }
        if (_selected.any((s) => s.path == path)) {
          skippedNames.add('「${file.name}」已经在列表里了');
          continue;
        }
        var size = file.lengthSync() ?? 0;
        if (size == 0) {
          try {
            size = await File(path).length();
          } catch (e, st) {
            AppLog.warn('选择文件', '读取压缩包大小失败，已跳过：${file.name}',
                error: e, stackTrace: st, data: {'路径': path});
            continue;
          }
        }
        _selected.add(SelectedArchive(path: path, name: file.name, size: size));
        AppLog.info('选择文件', '已加入压缩包：${file.name}', data: {
          '路径': path,
          '大小': size,
        });
        added++;
      }
      _pickNotice = skippedNames.isEmpty ? null : skippedNames.join('；');
    }
    if (added == 0) {
      if (_pickNotice == null && skippedNames.isNotEmpty) {
        _pickNotice = skippedNames.join('；');
      }
      notifyListeners();
      return;
    }
    // 选中后回到首页顶部状态：清掉上一批的结果。
    if (_status != TaskStatus.running) {
      _resetTaskState();
    }
    notifyListeners();
    await _scanSelected();
  }

  Future<void> _scanSelected() async {
    _scanning = true;
    notifyListeners();
    for (final item in _selected) {
      if (item.summary != null || item.error != null) continue;
      try {
        final summary = item.is7z
            ? await TaskRunner.scanSevenZip(item.path)
            : await TaskRunner.scan(item.path);
        item.summary = summary;
        if (summary.detectedContent == ArchiveContentKind.comic) {
          AppLog.info(
            '识别',
            '自动识别为漫画：${item.name}（${summary.detectionReason}）',
            data: {'路径': item.path, '图片数': summary.imageCount},
          );
        }
        if (!summary.hasImages) {
          item.error = '压缩包里没有可压缩的图片（支持 jpg / png / webp / bmp / tiff）';
          AppLog.warn('扫描', '压缩包里没有可压缩的图片：${item.name}', data: {
            '路径': item.path,
            '文件大小': item.size,
            '是否7z': item.is7z,
          });
        }
      } catch (e, st) {
        item.error = e is ArchiveFormatException ? e.message : '无法读取压缩包：$e';
        AppLog.error('扫描', '读取压缩包失败：${item.name}', error: e, stackTrace: st, data: {
          '路径': item.path,
          '文件大小': item.size,
          '是否7z': item.is7z,
          '提示': item.error,
        });
      }
      notifyListeners();
    }
    _scanning = false;
    notifyListeners();
  }

  void removeSelected(SelectedArchive item) {
    if (_status == TaskStatus.running) return;
    _selected.remove(item);
    _deleteZipCache(item.zipPath);
    // 全部移除后同时清理系统文件选择器复制到缓存的副本。
    if (_selected.isEmpty) _clearPickerCache();
    notifyListeners();
  }

  /// 清理文件选择器复制到 App 缓存里的压缩包副本（仅系统缓存，不动用户原文件）。
  void _clearPickerCache() {
    unawaited(FilePicker.clearTemporaryFiles().catchError((_) {}));
  }

  // ------------------------------------------------------------ 开始批量任务

  Future<void> start() async {
    if (_status == TaskStatus.running) return;
    final jobs = _selected.where(_readyToCompress).toList(growable: false);
    final skippedSmall = _selected
        .where((s) => s.ready && isBelowMinSize(s))
        .toList(growable: false);
    if (skippedSmall.isNotEmpty) {
      AppLog.info('压缩', '小于最小体积门槛，跳过未压缩', data: {
        '门槛字节': _minSkipBytes,
        '门槛大小': formatBytes(_minSkipBytes),
        '跳过个数': skippedSmall.length,
        '跳过列表': skippedSmall.map((s) => '${s.name}（${formatBytes(s.size)}）').join('；'),
      });
    }
    if (jobs.isEmpty) return;

    _resetTaskState();
    _status = TaskStatus.running;
    _jobCount = jobs.length;
    _currentJobIndex = 0;
    _overallFraction = 0;
    notifyListeners();

    final Directory outDir;
    try {
      outDir = await _outputDirectory();
      await outDir.create(recursive: true);
    } catch (e, st) {
      _status = TaskStatus.error;
      _errorMessage = friendlyFileError(e, fallback: '无法创建输出目录，请检查存储权限和剩余空间');
      AppLog.error(
        '压缩',
        '无法创建输出目录',
        error: e,
        stackTrace: st,
        data: {..._logOptions()},
      );
      notifyListeners();
      return;
    }
    AppLog.info('压缩', '开始批量压缩', data: {
      '压缩包数量': jobs.length,
      '输出目录': outDir.path,
      '压缩包': jobs
          .map((s) => '${s.name}（${s.size} 字节，${s.summary?.imageCount ?? 0} 张图）')
          .join('；'),
      ..._logOptions(),
    });

    for (var i = 0; i < jobs.length; i++) {
      if (_cancelRequested) break;
      final item = jobs[i];
      _currentJobIndex = i;
      _currentJobName = item.name;
      _progress = null;
      _jobStartedAt = DateTime.now();
      notifyListeners();

      // 7z / cb7：先解成临时 zip，再走完全相同的压缩流程。
      final String zipSource;
      try {
        zipSource = await _ensureZipSource(item);
      } on TaskCancelledException {
        _cancelRequested = true;
        AppLog.info('压缩', '用户取消（7z 解压阶段）：${item.name}', data: {'输入': item.path});
        break;
      } on TaskFailureException catch (e, st) {
        _jobErrors.add('${item.name}：${e.message}');
        _logJobFailure(item, e.message,
            error: e.detail ?? e,
            stackTrace: e.remoteStack ?? st,
            phase: '7z 解压失败：${item.name}');
        notifyListeners();
        continue;
      } on ArchiveFormatException catch (e, st) {
        _jobErrors.add('${item.name}：${e.message}');
        _logJobFailure(item, e.message,
            error: e, stackTrace: st, phase: '7z 解压失败：${item.name}');
        notifyListeners();
        continue;
      } catch (e, st) {
        final msg = friendlyFileError(e, fallback: '解压 7z 失败，文件可能已损坏');
        _jobErrors.add('${item.name}：$msg');
        _logJobFailure(item, msg,
            error: e, stackTrace: st, phase: '7z 解压失败：${item.name}');
        notifyListeners();
        continue;
      }
      final base = stemOf(item.path);
      final ext = _outputExtensionFor(item);
      // 桌面端：默认直接输出到原压缩包所在文件夹；
      // 安卓：原文件在系统限制下不能直接写，先放 App 目录，压完再由系统接口写回原文件夹。
      String outPath;
      final sameFolderDesktop =
          _outputSameFolder && !Platform.isAndroid && !Platform.isIOS;
      if (sameFolderDesktop) {
        final srcDir = Directory(p.dirname(item.path));
        outPath = srcDir.existsSync()
            ? await _uniqueOutputPath(
                srcDir, '${base}_compressed$ext')
            : await _uniqueOutputPath(outDir, '${base}_compressed$ext');
      } else {
        outPath = await _uniqueOutputPath(outDir, '${base}_compressed$ext');
      }
      final itemOptions = effectiveOptionsFor(item);
      final job = ArchiveJob(
        sourcePath: zipSource,
        outputPath: outPath,
        options: itemOptions,
      );

      AppLog.info('压缩', '开始处理压缩包：${item.name}', data: {
        '输入': item.path,
        '压缩源': zipSource,
        '输出': outPath,
        '进度': '第 ${i + 1}/${jobs.length} 个',
        '文件大小': item.size,
        ..._logOptions(item: item),
      });

      try {
        final handle = TaskRunner.run(
          job,
          onProgress: (progress) {
            if (_status != TaskStatus.running) return;
            _progress = progress;
            _overallFraction = (i + progress.fraction) / jobs.length;
            notifyListeners();
          },
        );
        _handle = handle;
        if (_cancelRequested) handle.cancel();
        var result = await handle.future;
        if (zipSource != item.path) {
          // 7z 输入：结果里的 sourcePath 记回用户的原 7z 文件（删除原包、界面上显示都靠它），
          // readPath 保留临时 zip 供预览读取。
          result = result.copyWith(sourcePath: item.path, originalSize: item.size);
        }
        // 安卓：复制到公共目录——优先写回原压缩包所在文件夹，不行再存到“下载/压图”。
        if (Platform.isAndroid) {
          final saved = await DownloadsSaver.saveToDownloads(
            result.outputPath,
            baseNameOf(result.outputPath),
            originalDocUri: _outputSameFolder ? item.docUri : null,
          );
          if (saved != null) result = result.copyWithSavedTo(saved);
        }
        _results.add(result);
        for (final img in result.images.where((i) => !i.ok)) {
          final stack = img.errorStack;
          AppLog.error(
            '压缩',
            '图片未能压缩，已原样保留：${item.name} / ${img.name}',
            error: img.error,
            stackTrace: (stack == null || stack.trim().isEmpty)
                ? null
                : StackTrace.fromString(stack),
            data: {
              '输入': item.path,
              '输出': outPath,
              '条目': img.name,
              '原大小': img.originalBytes,
              '损坏(CRC)': img.corrupt,
            },
          );
        }
        AppLog.info('压缩', '压缩包处理完成：${item.name}', data: {
          '输入': item.path,
          '输出': result.outputPath,
          '原大小': result.originalSize,
          '输出大小': result.outputSize,
          '图片数': result.images.length,
          '失败图片数': result.failedCount,
          '损坏图片数': result.corruptCount,
          '达到目标': result.reachedTarget,
          '耗时毫秒': result.elapsedMs,
        });
        _overallFraction = (i + 1) / jobs.length;
      } on TaskCancelledException {
        _cancelRequested = true;
        AppLog.info('压缩', '用户取消：${item.name}', data: {
          '输入': item.path,
          '输出': outPath,
        });
        break;
      } on TaskFailureException catch (e, st) {
        _jobErrors.add('${item.name}：${e.message}');
        _logJobFailure(
          item,
          e.message,
          error: e.detail ?? e,
          stackTrace: e.remoteStack ?? st,
          zipSource: zipSource,
          outputPath: outPath,
        );
      } on ArchiveFormatException catch (e, st) {
        _jobErrors.add('${item.name}：${e.message}');
        _logJobFailure(
          item,
          e.message,
          error: e,
          stackTrace: st,
          zipSource: zipSource,
          outputPath: outPath,
        );
      } catch (e, st) {
        final msg = e is OutputReplaceException
            ? e.message
            : friendlyFileError(
                e, fallback: '压缩失败，请确认存储空间充足且输出文件未被其他程序占用');
        _jobErrors.add('${item.name}：$msg');
        _logJobFailure(
          item,
          msg,
          error: e,
          stackTrace: st,
          zipSource: zipSource,
          outputPath: outPath,
        );
      }
      notifyListeners();
    }

    _handle = null;
    _currentJobName = null;
    _jobStartedAt = null;

    if (_cancelRequested) {
      _status = TaskStatus.cancelled;
    } else if (_results.isNotEmpty) {
      _status = TaskStatus.done;
      _overallFraction = 1;
    } else {
      _status = TaskStatus.error;
      _errorMessage = _jobErrors.isNotEmpty ? _jobErrors.first : '没有完成任何压缩包';
    }
    AppLog.info('压缩', '批量压缩结束', data: {
      '状态': _status.name,
      '成功压缩包数': _results.length,
      '失败压缩包数': _jobErrors.length,
      '已请求取消': _cancelRequested,
      if (_errorMessage != null) '错误': _errorMessage,
    });
    notifyListeners();
  }

  /// 出错后重试：保留已选压缩包，重新开始这一批。
  Future<void> retry() {
    if (_status == TaskStatus.running) return Future.value();
    AppLog.info('操作', '用户点击重试压缩', data: {
      '上次状态': _status.name,
      '压缩包数': _selected.where((s) => s.ready).length,
    });
    _resetTaskState();
    notifyListeners();
    return start();
  }

  /// 请求取消：当前这张图处理完后停止。
  void cancel() {
    if (_status != TaskStatus.running) return;
    if (_cancelRequested) return;
    _cancelRequested = true;
    _handle?.cancel();
    _convertHandle?.cancel();
    AppLog.info('操作', '用户请求取消压缩', data: {
      '当前压缩包': _currentJobName ?? '',
      '进度': '${(_currentJobIndex + 1)}/$_jobCount',
    });
    notifyListeners();
  }

  /// 离开任务页、回到首页：清空这一批的结果、已选压缩包和缓存副本。
  void resetTask() {
    if (_status == TaskStatus.running) return;
    // 已经另存到“下载/压图”的结果，把 App 内部的临时副本删掉，省一份空间。
    for (final r in _results) {
      if (r.savedTo == null) continue;
      try {
        final f = File(r.outputPath);
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
    for (final s in _selected) {
      _deleteZipCache(s.zipPath);
      s.zipPath = null;
    }
    _resetTaskState();
    _selected.clear();
    _clearPickerCache();
    notifyListeners();
  }

  void _deleteZipCache(String? path) {
    if (path == null) return;
    try {
      final f = File(path);
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
  }

  /// 当前设置下这个压缩包的输出扩展名（含点）。
  String _outputExtensionFor(SelectedArchive item) {
    switch (_outputArchive) {
      case OutputArchive.zip:
        return '.zip';
      case OutputArchive.cbz:
        return '.cbz';
      case OutputArchive.follow:
        return item.is7z ? '.zip' : extensionOf(item.path);
    }
  }

  /// 取得能直接按 zip 读取的源文件路径：zip/cbz 就是原文件；7z/cb7 先解成临时 zip（会缓存）。
  SevenZipConvertHandle? _convertHandle;

  Future<String> _ensureZipSource(SelectedArchive item) async {
    if (!item.is7z) return item.path;
    final cached = item.zipPath;
    if (cached != null && File(cached).existsSync()) return cached;
    item.converting = true;
    notifyListeners();
    try {
      // 缓存标识要能区分“同名但不同位置/内容变过的文件”：
      // 键中包含文件名、所在目录、大小与修改时间，避免同名同大小的不同文件共用缓存。
      var mtimeMs = 0;
      try {
        mtimeMs = File(item.path).lastModifiedSync().millisecondsSinceEpoch;
      } catch (_) {}
      final tmp = await getTemporaryDirectory();
      final dir = Directory(p.join(tmp.path, '7z_cache'));
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final sig = '${item.name}|${p.dirname(item.path)}|${item.size}|$mtimeMs';
      final key = _stableCacheKey(sig);
      final outPath = p.join(dir.path, '$key.zip');
      if (File(outPath).existsSync()) {
        item.zipPath = outPath;
        return outPath;
      }
      _progress = TaskProgress(
        stage: '解压 7z',
        finished: 0,
        total: 0,
        currentName: item.name,
        fraction: 0.01,
      );
      notifyListeners();
      final handle = TaskRunner.convertSevenZip(
        sourcePath: item.path,
        outputPath: outPath,
        onProgress: (done, total) {
          if (_status != TaskStatus.running) return;
          _progress = TaskProgress(
            stage: '解压 7z',
            finished: done,
            total: total,
            currentName: item.name,
            fraction: total <= 0 ? 0.01 : 0.01 + 0.07 * (done / total),
          );
          notifyListeners();
        },
      );
      _convertHandle = handle;
      if (_cancelRequested) handle.cancel();
      try {
        await handle.future;
      } finally {
        _convertHandle = null;
      }
      if (_cancelRequested) {
        _deleteZipCache(outPath);
        throw const TaskCancelledException();
      }
      item.zipPath = outPath;
      return outPath;
    } catch (_) {
      // 转换失败或被取消：不留下写了一半的临时 zip。
      _deleteZipCache(item.zipPath);
      item.zipPath = null;
      rethrow;
    } finally {
      item.converting = false;
      notifyListeners();
    }
  }

  /// 缓存文件名的稳定摘要（FNV-1a 32 位），不依赖运行时随机的 hashCode。
  static String _stableCacheKey(String text) {
    var hash = 0x811C9DC5;
    for (final byte in utf8.encode(text)) {
      hash ^= byte;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return '${hash.toRadixString(16).padLeft(8, '0')}_${text.length}';
  }

  void _resetTaskState() {
    _status = TaskStatus.idle;
    _progress = null;
    _currentJobIndex = 0;
    _jobCount = 0;
    _currentJobName = null;
    _overallFraction = 0;
    _results.clear();
    _deletedOriginals.clear();
    _jobErrors.clear();
    _deleteErrors.clear();
    _errorMessage = null;
    _cancelRequested = false;
    _handle = null;
    _convertHandle = null;
    _jobStartedAt = null;
  }

  Future<Directory> _outputDirectory() async {
    Directory? base;
    try {
      // Android：用 App 专属外部目录，文件管理器 / 数据线能看到，也不需要存储权限。
      if (Platform.isAndroid) {
        base = await getExternalStorageDirectory();
      }
    } catch (_) {
      base = null;
    }
    base ??= await getApplicationDocumentsDirectory();
    return Directory(p.join(base.path, '压图输出'));
  }

  Future<String> _uniqueOutputPath(Directory dir, String fileName) async {
    var candidate = p.join(dir.path, fileName);
    var index = 1;
    while (await File(candidate).exists()) {
      final stem = stemOf(fileName);
      final ext = extensionOf(fileName);
      candidate = p.join(dir.path, '${stem}_$index$ext');
      index++;
    }
    return candidate;
  }

  // ------------------------------------------------------------ 分享 / 预览

  /// 把这一批（或单个）输出压缩包交给系统分享（可存到文件管理器、网盘、发给电脑）。
  Future<void> shareResults({ArchiveResult? only}) async {
    final targets = only == null ? _results : [only];
    final files = targets.map((r) => XFile(r.outputPath)).toList();
    if (files.isEmpty) return;
    AppLog.info('分享', '调用系统分享', data: {
      '文件数': files.length,
      '文件': files.map((f) => f.path).join('；'),
    });
    try {
      await SharePlus.instance.share(
        ShareParams(files: files, subject: '压图 · 压缩结果'),
      );
    } catch (e, st) {
      AppLog.error('分享', '系统分享失败', error: e, stackTrace: st, data: {
        '文件': files.map((f) => f.path).join('；'),
      });
      rethrow;
    }
  }

  /// 压缩前预览：抽样这个压缩包里的几张图，按当前设置真实试压一遍，
  /// 返回原图 / 试压结果的临时文件路径和整包预估大小。
  Future<PreviewReport> buildCompressionPreview(SelectedArchive item) async {
    AppLog.info('预览', '生成压缩前预览：${item.name}', data: {
      '输入': item.path,
      '文件大小': item.size,
      '是否7z': item.is7z,
      ..._logOptions(item: item),
    });
    try {
      final zipSource = await _ensureZipSource(item);
      final tmp = await getTemporaryDirectory();
      final dir = p.join(tmp.path, 'preview_cache');
      return await TaskRunner.previewCompression(PreviewRequest(
        sourcePath: zipSource,
        options: effectiveOptionsFor(item),
        tempDir: dir,
      ));
    } on TaskFailureException catch (e, st) {
      AppLog.error('预览', '生成压缩前预览失败：${item.name}',
          error: e.detail ?? e,
          stackTrace: e.remoteStack ?? st,
          data: {
            '输入': item.path,
            '原因': e.message,
            ..._logOptions(item: item),
          });
      rethrow;
    } catch (e, st) {
      AppLog.error('预览', '生成压缩前预览失败：${item.name}',
          error: e,
          stackTrace: st,
          data: {
            '输入': item.path,
            '文件大小': item.size,
            '是否7z': item.is7z,
            ..._logOptions(item: item),
          });
      rethrow;
    }
  }

  /// 删掉压缩前预览留下的临时图片（离开预览页时调用）。
  Future<void> clearCompressionPreviewCache() async {
    try {
      final tmp = await getTemporaryDirectory();
      final dir = Directory(p.join(tmp.path, 'preview_cache'));
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    } catch (_) {}
  }

  /// 读取某张图片压缩前、后的原始字节（在后台 Isolate 中解压 zip）。
  Future<Uint8ListPair> loadPreview(ArchiveResult result, ImageResult image) async {
    try {
      return await TaskRunner.readEntries(
        result.readPath,
        image.name,
        compressedArchivePath: result.outputPath,
        compressedEntryName: image.outputName,
      );
    } catch (e, st) {
      AppLog.error('预览', '读取预览图片失败：${image.name}',
          error: e,
          stackTrace: st,
          data: {
            '源压缩包': result.readPath,
            '输出压缩包': result.outputPath,
            '原条目': image.name,
            '输出条目': image.outputName,
          });
      rethrow;
    }
  }
}