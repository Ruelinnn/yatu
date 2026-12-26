import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../core/app_log.dart';
import '../theme/app_theme.dart';
import 'widgets/desktop.dart';

/// 运行日志页：查看、复制、清空本机日志，出错时用来追溯时间、操作、路径、错误和堆栈。
class LogScreen extends StatefulWidget {
  const LogScreen({super.key});

  @override
  State<LogScreen> createState() => _LogScreenState();
}

class _LogScreenState extends State<LogScreen> {
  static const int _displayLines = 800;

  String _text = '';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    final text = AppLog.readText(maxLines: _displayLines);
    if (!mounted) return;
    setState(() {
      _text = text;
      _loading = false;
    });
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _copyAll() async {
    final full = AppLog.readText(maxLines: 0);
    final text = full.trim().isEmpty ? '（暂无日志）' : full;
    await Clipboard.setData(ClipboardData(text: text));
    _snack('已复制全部日志');
  }

  Future<void> _confirmClear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清空运行日志？'),
        content: const Text('会删除本机保存的全部日志（包括历史轮转文件），清空后无法恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    AppLog.clear();
    _reload();
    _snack('日志已清空');
  }

  Future<void> _openFolder() async {
    final ok = await AppLog.openLogFolder();
    if (!ok) {
      _snack('打不开日志文件夹，可以直接点「复制」');
    }
  }

  @override
  Widget build(BuildContext context) {
    final desktop = isDesktopPlatform(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    final content = Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
          color: scheme.surfaceContainerLow,
          child: Row(
            children: [
              Icon(Icons.folder_outlined, size: 16, color: scheme.onSurfaceVariant),
              const SizedBox(width: 8),
              Expanded(
                child: SelectableText(
                  AppLog.logFilePath == null
                      ? '日志文件尚未初始化（当前只保留本次运行的记录）'
                      : '日志文件：${AppLog.logFilePath}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                '仅保存在本机',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        if (AppLog.lastWriteError != null)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
            color: scheme.errorContainer,
            child: Text(
              '日志文件写入异常：${AppLog.lastWriteError}（当前仍可在本页查看本次运行的内存记录）',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onErrorContainer,
              ),
            ),
          ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1280),
                child: Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: scheme.outlineVariant.withValues(alpha: 0.55),
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: _loading
                      ? const Center(child: CircularProgressIndicator())
                      : _text.trim().isEmpty
                          ? Center(
                              child: Text(
                                '还没有日志记录。压缩、预览或界面出错后，这里会留下对应的时间和堆栈。',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            )
                          : SingleChildScrollView(
                              padding: const EdgeInsets.all(18),
                              child: SelectableText(
                                _text,
                                key: const Key('log_text'),
                                style: TextStyle(
                                  fontFamily: 'Consolas',
                                  fontFamilyFallback: kSansFallback,
                                  fontSize: 12.5,
                                  height: 1.55,
                                  color: scheme.onSurface,
                                ),
                              ),
                            ),
                ),
              ),
            ),
          ),
        ),
      ],
    );

    if (desktop) {
      return Scaffold(
        body: Column(
          children: [
            DesktopPageBar(
              title: '运行日志',
              subtitle: '显示最近 $_displayLines 行，完整内容可打开日志文件夹或复制',
              onBack: () => Navigator.of(context).maybePop(),
              actions: [
                TextButton.icon(
                  onPressed: _reload,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('刷新'),
                ),
                TextButton.icon(
                  onPressed: _copyAll,
                  icon: const Icon(Icons.copy_rounded, size: 18),
                  label: const Text('复制'),
                ),
                if (AppLog.canOpenFolder)
                  TextButton.icon(
                    onPressed: _openFolder,
                    icon: const Icon(Icons.folder_open_rounded, size: 18),
                    label: const Text('打开文件夹'),
                  ),
                TextButton.icon(
                  onPressed: _confirmClear,
                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                  label: const Text('清空'),
                ),
              ],
            ),
            Expanded(child: content),
          ],
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('运行日志'),
        actions: [
          IconButton(
            tooltip: '刷新',
            onPressed: _reload,
            icon: const Icon(Icons.refresh_rounded),
          ),
          IconButton(
            tooltip: '复制全部日志',
            onPressed: _copyAll,
            icon: const Icon(Icons.copy_rounded),
          ),
          IconButton(
            tooltip: '清空日志',
            onPressed: _confirmClear,
            icon: const Icon(Icons.delete_outline_rounded),
          ),
        ],
      ),
      body: content,
    );
  }
}