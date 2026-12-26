import 'package:material_ui/material_ui.dart';

import '../core/formats.dart';
import '../core/models.dart';
import '../state/app_controller.dart';
import '../theme/app_theme.dart';
import 'log_screen.dart';
import 'preview_screen.dart';
import 'widgets/common.dart';
import 'widgets/desktop.dart';

/// 压缩任务页：进行中显示进度，完成后显示结果与图片明细。
///
/// 电脑端使用桌面顶栏、线性进度条和正常宽度按钮；手机端保留原来的居中进度环与大按钮。
class TaskScreen extends StatelessWidget {
  const TaskScreen({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final status = controller.status;
        final running = status == TaskStatus.running;
        final desktop = isDesktopPlatform(context);
        final body = switch (status) {
          TaskStatus.running => desktop
              ? _RunningDesktopView(controller: controller)
              : _RunningView(controller: controller),
          TaskStatus.done => _ResultView(controller: controller, desktop: desktop),
          TaskStatus.error => _ErrorView(controller: controller, desktop: desktop),
          TaskStatus.cancelled =>
            _CancelledView(controller: controller, desktop: desktop),
          TaskStatus.idle => const SizedBox.shrink(),
        };
        return PopScope(
          canPop: !running,
          onPopInvokedWithResult: (didPop, result) {
            if (didPop) {
              controller.resetTask();
              return;
            }
            _confirmCancel(context);
          },
          child: Scaffold(
            appBar: desktop
                ? null
                : AppBar(
                    automaticallyImplyLeading: !running,
                    title: Text(_title(controller)),
                  ),
            body: desktop
                ? Column(
                    children: [
                      DesktopPageBar(
                        title: _title(controller),
                        subtitle: status == TaskStatus.running
                            ? (controller.currentJobName ?? '')
                            : null,
                        onBack: running
                            ? null
                            : () {
                                controller.resetTask();
                                Navigator.of(context).maybePop();
                              },
                        actions: [
                          if (running)
                            controller.cancelRequested
                                ? const OutlinedButton(
                                    onPressed: null,
                                    child: Text('正在停止…'),
                                  )
                                : OutlinedButton.icon(
                                    onPressed: controller.cancel,
                                    icon: const Icon(Icons.close_rounded, size: 18),
                                    label: const Text('取消压缩'),
                                  ),
                          if (status == TaskStatus.done && _hasIssues(controller))
                            TextButton.icon(
                              onPressed: () => _openLogs(context),
                              icon: const Icon(Icons.receipt_long_outlined, size: 18),
                              label: const Text('查看日志'),
                            ),
                        ],
                      ),
                      Expanded(child: body),
                    ],
                  )
                : body,
          ),
        );
      },
    );
  }

  static String _title(AppController c) {
    return switch (c.status) {
      TaskStatus.running => c.jobCount > 1
          ? '正在压缩 ${c.currentJobIndex + 1} / ${c.jobCount}'
          : '正在压缩',
      TaskStatus.done => _hasIssues(c) ? '部分成功' : '压缩完成',
      TaskStatus.error => '压缩失败',
      TaskStatus.cancelled => '已取消',
      TaskStatus.idle => '压图',
    };
  }

  /// 是否有压缩包未达标、图片未压成、原图损坏或整包失败的情况。
  /// 只要存在其一，结果就只能算“部分成功”，不能显示为全部完成。
  static bool _hasIssues(AppController c) {
    if (c.jobErrors.isNotEmpty) return true;
    for (final r in c.results) {
      if (!r.reachedTarget || r.failedCount > 0 || r.corruptCount > 0) return true;
    }
    return false;
  }

  Future<void> _confirmCancel(BuildContext context) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('取消压缩？'),
        content: const Text('当前这张图片处理完后停止，不会保存半成品压缩包。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('继续压缩'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(88, 44)),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('取消压缩'),
          ),
        ],
      ),
    );
    if (yes == true) controller.cancel();
  }
}

// ------------------------------------------------------------------ 进行中

void _openLogs(BuildContext context) {
  Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => const LogScreen()),
  );
}

/// 电脑端进行中页面：百分比 + 横向进度条 + 任务详情卡片，不用手机的大进度环和整行大按钮。
class _RunningDesktopView extends StatelessWidget {
  const _RunningDesktopView({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final progress = controller.progress;
    final fraction = controller.overallFraction.clamp(0.0, 1.0);
    final percent = (fraction * 100).round();
    final multi = controller.jobCount > 1;
    final stopping = controller.cancelRequested;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 940),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(32, 36, 32, 36),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                multi ? '全部压缩包进度' : '总体进度',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '$percent%',
                    style: theme.textTheme.displaySmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(width: 18),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 9),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: fraction <= 0 ? null : fraction,
                          minHeight: 8,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 26),
              Card(
                color: scheme.surfaceContainerLow,
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          if (multi) ...[
                            InfoPill(
                              '第 ${controller.currentJobIndex + 1} / ${controller.jobCount} 个压缩包',
                              background: scheme.secondaryContainer,
                              foreground: scheme.onSecondaryContainer,
                            ),
                            const SizedBox(width: 10),
                          ],
                          Expanded(
                            child: Text(
                              controller.currentJobName ?? '',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleLarge,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 20),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              progress?.stage ?? '准备中…',
                              style: theme.textTheme.titleMedium,
                            ),
                          ),
                          if (progress != null && progress.total > 0)
                            Text(
                              '${progress.finished} / ${progress.total} 张',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      LinearProgressIndicator(
                        value: progress?.fraction,
                        minHeight: 6,
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Icon(Icons.insert_drive_file_outlined,
                              size: 15, color: scheme.onSurfaceVariant),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              progress?.currentName ?? '正在读取压缩包目录…',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      const Divider(),
                      const SizedBox(height: 14),
                      Text(
                        controller.currentEta != null
                            ? '${multi ? '当前压缩包' : '总体'}还需 ${formatDuration(controller.currentEta!)} · 压缩在后台线程运行，界面不会卡住'
                            : (stopping
                                ? '正在停止：当前这张图片处理完后结束，不会保存半成品'
                                : '压缩在后台线程运行，处理当前图片时界面不会卡住'),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RunningView extends StatelessWidget {
  const _RunningView({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final progress = controller.progress;
    final fraction = controller.overallFraction.clamp(0.0, 1.0);
    final percent = (fraction * 100).round();
    final multi = controller.jobCount > 1;
    final stopping = controller.cancelRequested;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
      child: Column(
        children: [
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: Column(
                    children: [
                      SizedBox(
                        width: 188,
                        height: 188,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            SizedBox.expand(
                              child: CircularProgressIndicator(
                                value: fraction <= 0 ? null : fraction,
                                strokeWidth: 12,
                                backgroundColor: scheme.surfaceContainerHighest,
                              ),
                            ),
                            Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '$percent%',
                                  style: theme.textTheme.displaySmall?.copyWith(
                                    fontWeight: FontWeight.w800,
                                    fontFeatures: const [FontFeature.tabularFigures()],
                                  ),
                                ),
                                Text(
                                  multi ? '全部压缩包进度' : '总体进度',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 24),
                      if (multi) ...[
                        InfoPill(
                          '第 ${controller.currentJobIndex + 1} / ${controller.jobCount} 个压缩包',
                          background: scheme.secondaryContainer,
                          foreground: scheme.onSecondaryContainer,
                        ),
                        const SizedBox(height: 10),
                      ],
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Text(
                          controller.currentJobName ?? '',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                      const SizedBox(height: 14),
                      // 当前压缩包内的进度：阶段 + 已处理张数 + 当前文件。
                      Card(
                        color: scheme.surfaceContainerLow,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(Icons.image_outlined, size: 18, color: scheme.primary),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      multi ? '当前压缩包' : '当前进度',
                                      style: theme.textTheme.labelLarge?.copyWith(
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                  if (progress != null && progress.total > 0)
                                    Text(
                                      '${progress.finished} / ${progress.total} 张',
                                      style: theme.textTheme.bodySmall?.copyWith(
                                        color: scheme.onSurfaceVariant,
                                        fontFeatures: const [FontFeature.tabularFigures()],
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Text(
                                progress?.stage ?? '准备中…',
                                style: theme.textTheme.titleSmall
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                              const SizedBox(height: 10),
                              LinearProgressIndicator(
                                value: progress?.fraction,
                                minHeight: 6,
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Icon(Icons.insert_drive_file_outlined,
                                      size: 14, color: scheme.onSurfaceVariant),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      progress?.currentName ?? '正在读取压缩包目录…',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodySmall?.copyWith(
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        controller.currentEta != null
                            ? '${multi ? '当前压缩包' : '预计'}还需${formatDuration(controller.currentEta!)} · 在后台处理，切换到其他应用不会中断'
                            : '在后台处理，切换到其他应用不会中断',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          if (stopping)
            FilledButton.tonalIcon(
              onPressed: null,
              icon: const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              label: const Text('正在停止…'),
            )
          else
            OutlinedButton.icon(
              onPressed: controller.cancel,
              icon: const Icon(Icons.close_rounded),
              label: const Text('取消压缩'),
            ),
          if (stopping) ...[
            const SizedBox(height: 8),
            Text(
              '当前这张图片处理完后停止，不会保存半成品',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------ 结果

class _ResultView extends StatelessWidget {
  const _ResultView({required this.controller, this.desktop = false});

  final AppController controller;
  final bool desktop;

  @override
  Widget build(BuildContext context) {
    final results = controller.results;
    final scheme = Theme.of(context).colorScheme;
    final deleteNote = Text(
      '建议先点图片预览，确认压缩效果满意后再删原文件（删除后不可恢复）',
      textAlign: desktop ? TextAlign.left : TextAlign.center,
      style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
    );
    final shareButton = FilledButton.icon(
      onPressed: () => _share(context),
      icon: const Icon(Icons.ios_share_rounded),
      label: Text(
        results.length > 1
            ? '保存 / 分享全部（${results.length} 个压缩包）'
            : '保存 / 分享压缩包',
      ),
    );
    final deleteButton = controller.deletableOriginalCount > 0
        ? OutlinedButton.icon(
            style: OutlinedButton.styleFrom(foregroundColor: scheme.error),
            onPressed: () => _confirmDeleteOriginals(context),
            icon: const Icon(Icons.delete_outline_rounded),
            label: Text('删除原压缩包（${controller.deletableOriginalCount} 个）'),
          )
        : null;
    final backButton = OutlinedButton.icon(
      onPressed: () {
        controller.resetTask();
        Navigator.of(context).pop();
      },
      icon: const Icon(Icons.refresh_rounded),
      label: const Text('返回首页'),
    );

    // 结果可能包含数百张图片，统一拍平成列表交给 ListView.builder 按需构建。
    final children = <Widget>[
      _SummaryCard(controller: controller),
      if (controller.jobErrors.isNotEmpty) ...[
        const SizedBox(height: 16),
        _JobErrorsCard(
          messages: controller.jobErrors,
          onViewLogs: () => _openLogs(context),
        ),
      ],
    ];
    for (final result in results) {
      children.add(const SizedBox(height: 18));
      children.add(_ResultSectionHeader(controller: controller, result: result));
      for (final image in result.images) {
        children.add(Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: _ImageTile(controller: controller, result: result, image: image),
        ));
      }
    }
    if (desktop) {
      children.addAll([
        const SizedBox(height: 20),
        Wrap(
          spacing: 12,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            shareButton,
            ?deleteButton,
            backButton,
          ],
        ),
        if (deleteButton != null) ...[
          const SizedBox(height: 8),
          deleteNote,
        ],
      ]);
    } else {
      children.addAll([
        const SizedBox(height: 12),
        shareButton,
        if (deleteButton != null) ...[
          const SizedBox(height: 10),
          deleteButton,
          const SizedBox(height: 6),
          Center(child: deleteNote),
        ],
        const SizedBox(height: 10),
        backButton,
      ]);
    }

    return ListView.builder(
      padding: desktop
          ? const EdgeInsets.fromLTRB(32, 22, 32, 40)
          : const EdgeInsets.fromLTRB(20, 4, 20, 32),
      itemCount: children.length,
      itemBuilder: (context, index) => Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: desktop ? 1020 : 920),
          child: children[index],
        ),
      ),
    );
  }

  Future<void> _confirmDeleteOriginals(BuildContext context) async {
    final count = controller.deletableOriginalCount;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: Icon(Icons.delete_outline_rounded,
            color: Theme.of(ctx).colorScheme.error),
        title: const Text('删除原压缩包？'),
        content: Text(
          '将删除 $count 个原压缩包（压缩结果已保存到「下载/压图」或原文件夹）。\n'
          '删除后无法恢复，请确认已经预览过压缩效果。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final deleted = await controller.deleteOriginals();
    if (!context.mounted) return;
    final failures = controller.deleteErrors;
    final String message;
    if (deleted > 0 && failures.isEmpty) {
      message = '已删除 $deleted 个原压缩包';
    } else if (failures.isNotEmpty) {
      message = [
        if (deleted > 0) '已删除 $deleted 个原压缩包',
        ...failures,
      ].join('\n');
    } else {
      message = '没能删除原文件：请到文件管理器里手动删除（部分目录安卓不允许应用直接删）';
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        duration: failures.isNotEmpty
            ? const Duration(seconds: 6)
            : const Duration(seconds: 3),
      ),
    );
  }

  Future<void> _share(BuildContext context) async {
    try {
      await controller.shareResults();
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('分享失败，请确认存储空间充足后重试')));
      }
    }
  }
}

/// 批量里有压缩包没处理成功时的提示卡片。
class _JobErrorsCard extends StatelessWidget {
  const _JobErrorsCard({required this.messages, this.onViewLogs});

  final List<String> messages;
  final VoidCallback? onViewLogs;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: scheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.error_outline_rounded,
                    color: scheme.onErrorContainer, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '有 ${messages.length} 个压缩包没处理成功',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: scheme.onErrorContainer,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            for (final message in messages)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  message,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.4,
                    color: scheme.onErrorContainer,
                  ),
                ),
              ),
            if (onViewLogs != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    style: TextButton.styleFrom(
                      foregroundColor: scheme.onErrorContainer,
                    ),
                    onPressed: onViewLogs,
                    icon: const Icon(Icons.receipt_long_outlined, size: 18),
                    label: const Text('查看运行日志（含时间、路径与堆栈）'),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final saved = controller.totalSavedBytes;
    final percent = (controller.totalSavedRatio * 100).round();
    final count = controller.results.length;
    final missed =
        controller.results.where((r) => !r.reachedTarget).toList();
    final failedTotal =
        controller.results.fold<int>(0, (sum, r) => sum + r.failedCount);
    final corruptTotal =
        controller.results.fold<int>(0, (sum, r) => sum + r.corruptCount);
    final jobErrorCount = controller.jobErrors.length;
    final hasIssues =
        missed.isNotEmpty || failedTotal > 0 || jobErrorCount > 0;
    final ratio = controller.totalOriginalBytes <= 0
        ? null
        : controller.totalOutputBytes / controller.totalOriginalBytes;
    final issueParts = <String>[
      if (jobErrorCount > 0) '$jobErrorCount 个压缩包处理失败',
      if (missed.isNotEmpty) '${missed.length} 个压缩包未达到目标大小',
      if (failedTotal > 0) '$failedTotal 张图片未压缩成功',
    ];

    return Card(
      color: scheme.surfaceContainerHigh,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: hasIssues ? scheme.errorContainer : scheme.primaryContainer,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    hasIssues ? Icons.warning_amber_rounded : Icons.check_rounded,
                    color: hasIssues ? scheme.onErrorContainer : scheme.onPrimaryContainer,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        hasIssues ? '部分成功' : '压缩完成',
                        style: theme.textTheme.titleLarge,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        hasIssues
                            ? '${issueParts.join('，')}（未成功的内容已原样保留，详见下方说明）'
                            : (count > 1 ? ' 个压缩包全部处理成功' : '图片已全部处理完成'),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: hasIssues ? scheme.error : scheme.onSurfaceVariant,
                          fontWeight: hasIssues ? FontWeight.w600 : null,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: _Stat(label: '压缩前', value: formatBytes(controller.totalOriginalBytes)),
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 6, left: 4, right: 4),
                  child: Icon(Icons.arrow_forward_rounded, color: scheme.onSurfaceVariant),
                ),
                Expanded(
                  child: _Stat(
                    label: '压缩后',
                    value: formatBytes(controller.totalOutputBytes),
                    highlight: true,
                  ),
                ),
                if (ratio != null) ...[
                  const SizedBox(width: 12),
                  Expanded(
                    child: _Stat(
                      label: '压缩率',
                      value: '${(ratio * 100).round()}%',
                    ),
                  ),
                ],
              ],
            ),
            if (ratio != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '压缩率 = 压缩后体积 ÷ 压缩前体积，越小说明省得越多',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            const SizedBox(height: 16),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: scheme.secondaryContainer,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  Icon(Icons.savings_outlined, size: 20, color: scheme.onSecondaryContainer),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      saved >= 0
                          ? '共省下 ${formatBytes(saved)}，体积减少 $percent%'
                          : '体积增加了 ${formatBytes(-saved)}，可以调大目标或保留原样',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: scheme.onSecondaryContainer,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Text(
              _countsSummary(controller),
              style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
            if (missed.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: scheme.errorContainer,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final r in missed)
                      Text(
                        '${baseNameOf(r.outputPath)}：实际 ${formatBytes(r.outputSize)}，'
                        '目标是 ${formatBytes(r.targetBytes)}。可以把目标调大一些，或换成“每张图片”模式',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onErrorContainer,
                          height: 1.4,
                        ),
                      ),
                  ],
                ),
              ),
            ],
            if (failedTotal > 0) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: scheme.tertiaryContainer,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Text(
                  corruptTotal > 0
                      ? '有 $failedTotal 张图片没压缩成功（原样保留）；其中 $corruptTotal 张是原图数据本身损坏（CRC 校验失败）'
                      : '有 $failedTotal 张图片没压缩成功（原样保留，原因见下方每张图的说明）',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onTertiaryContainer,
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 汇总成功、原样保留与失败张数，供结果摘要展示。
String _countsSummary(AppController controller) {
  var ok = 0;
  var skipped = 0;
  var failed = 0;
  for (final r in controller.results) {
    for (final image in r.images) {
      if (image.ok) {
        ok++;
        if (image.skipped) skipped++;
      } else {
        failed++;
      }
    }
  }
  final parts = <String>['成功 $ok 张'];
  if (skipped > 0) parts.add('其中原样保留 $skipped 张');
  if (failed > 0) parts.add('未压成 $failed 张');
  return '图片处理结果：${parts.join('，')}';
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value, this.highlight = false});

  final String label;
  final String value;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w800,
              color: highlight ? scheme.primary : scheme.onSurface,
            ),
          ),
        ),
      ],
    );
  }
}

class _ResultSectionHeader extends StatelessWidget {
  const _ResultSectionHeader({required this.controller, required this.result});

  final AppController controller;
  final ArchiveResult result;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final saved = result.savedRatio;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              children: [
                Icon(Icons.folder_zip_rounded,
                    size: 18, color: scheme.onSurfaceVariant),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    baseNameOf(result.outputPath),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
                IconButton(
                  tooltip: '保存 / 分享这个压缩包',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _shareOne(context),
                  icon: const Icon(Icons.ios_share_rounded, size: 20),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              '${formatBytes(result.originalSize)} → ${formatBytes(result.outputSize)} · '
              '${saved >= 0 ? '省 ${(saved * 100).round()}%' : '增大 ${(-saved * 100).round()}%'} · '
              '${result.images.length} 张图片',
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
          if (result.failedCount > 0)
            Padding(
              padding: const EdgeInsets.only(left: 4, top: 2),
              child: Text(
                result.corruptCount > 0
                    ? '有 ${result.failedCount} 张没压成（原样保留），其中 ${result.corruptCount} 张原图损坏'
                    : '有 ${result.failedCount} 张没压成（原样保留）',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.error,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          if (controller.isOriginalDeleted(result))
            Padding(
              padding: const EdgeInsets.only(left: 4, top: 2),
              child: Row(
                children: [
                  Icon(Icons.delete_sweep_outlined,
                      size: 14, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 4),
                  Text(
                    '原压缩包已删除',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            )
          else if (result.savedTo != null)
            Padding(
              padding: const EdgeInsets.only(left: 4, top: 2),
              child: Row(
                children: [
                  Icon(Icons.check_circle_rounded,
                      size: 14, color: scheme.primary),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      '已保存到「${result.savedTo}」',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _shareOne(BuildContext context) async {
    try {
      await controller.shareResults(only: result);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('分享失败，请确认存储空间充足后重试')));
      }
    }
  }
}

class _ImageTile extends StatelessWidget {
  const _ImageTile({
    required this.controller,
    required this.result,
    required this.image,
  });

  final AppController controller;
  final ArchiveResult result;
  final ImageResult image;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    final String detail;
    if (!image.ok) {
      detail = '${formatBytes(image.originalBytes)} · 未能压缩，已原样保留';
    } else if (image.skipped) {
      detail = '${formatBytes(image.originalBytes)} · 原本已达标，原样保留';
    } else {
      final dims = image.width != null ? ' · ${image.width}×${image.height}' : '';
      final q = image.quality != null ? ' · 质量 ${image.quality}' : '';
      detail = '${formatBytes(image.originalBytes)} → ${formatBytes(image.compressedBytes)}$dims$q';
    }

    final Widget badge;
    if (!image.ok) {
      badge = InfoPill(
        '失败',
        background: scheme.errorContainer,
        foreground: scheme.onErrorContainer,
      );
    } else if (image.skipped) {
      badge = const InfoPill('已达标');
    } else {
      badge = InfoPill(
        '-${(image.savedRatio * 100).round()}%',
        background: scheme.primaryContainer,
        foreground: scheme.onPrimaryContainer,
      );
    }

    return Card(
      child: InkWell(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => PreviewScreen(
              controller: controller,
              result: result,
              image: image,
            ),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: scheme.tertiaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _formatTag(image.outputFormat),
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: scheme.onTertiaryContainer,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      baseNameOf(image.name),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                    if (!image.ok && image.error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          image.corrupt
                              ? '失败原因：原图数据损坏（CRC 校验失败）'
                              : '失败原因：${image.error}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(color: scheme.error),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              badge,
            ],
          ),
        ),
      ),
    );
  }

  static String _formatTag(String format) {
    final f = format.toLowerCase();
    if (f == 'jpeg' || f == 'jpg') return 'JPG';
    if (f.isEmpty) return 'IMG';
    return f.length > 4 ? f.substring(0, 4).toUpperCase() : f.toUpperCase();
  }
}

// ------------------------------------------------------------------ 异常 / 取消

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.controller, this.desktop = false});

  final AppController controller;
  final bool desktop;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final message = SelectableText(
      controller.errorMessage ?? '未知错误',
      textAlign: desktop ? TextAlign.left : TextAlign.center,
      style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
    );
    final retry = FilledButton.icon(
      onPressed: controller.retry,
      icon: const Icon(Icons.refresh_rounded),
      label: const Text('重试'),
    );
    final logs = OutlinedButton.icon(
      onPressed: () => _openLogs(context),
      icon: const Icon(Icons.receipt_long_outlined),
      label: const Text('查看运行日志'),
    );
    final back = OutlinedButton(
      onPressed: () {
        controller.resetTask();
        Navigator.of(context).pop();
      },
      child: const Text('返回首页'),
    );

    if (desktop) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: scheme.errorContainer,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(Icons.error_outline_rounded,
                              size: 24, color: scheme.onErrorContainer),
                        ),
                        const SizedBox(width: 14),
                        Text('压缩没有完成', style: theme.textTheme.titleLarge),
                      ],
                    ),
                    const SizedBox(height: 18),
                    message,
                    const SizedBox(height: 10),
                    Text(
                      '完整的时间、输入/输出路径、错误信息和堆栈已写入运行日志，可在「设置 → 运行日志」里再次查看或复制。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 22),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [retry, logs, back],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 76,
              height: 76,
              decoration: BoxDecoration(color: scheme.errorContainer, shape: BoxShape.circle),
              child: Icon(Icons.error_outline_rounded, size: 38, color: scheme.onErrorContainer),
            ),
            const SizedBox(height: 20),
            Text('压缩没有完成', style: theme.textTheme.titleLarge),
            const SizedBox(height: 8),
            message,
            const SizedBox(height: 24),
            retry,
            const SizedBox(height: 10),
            logs,
            const SizedBox(height: 10),
            back,
          ],
        ),
      ),
    );
  }
}

class _CancelledView extends StatelessWidget {
  const _CancelledView({required this.controller, this.desktop = false});

  final AppController controller;
  final bool desktop;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final back = FilledButton(
      onPressed: () {
        controller.resetTask();
        Navigator.of(context).pop();
      },
      child: const Text('返回首页'),
    );

    if (desktop) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(Icons.stop_circle_outlined,
                            size: 24, color: scheme.onSurfaceVariant),
                      ),
                      const SizedBox(width: 14),
                      Text('已取消压缩', style: theme.textTheme.titleLarge),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    '没有保存半成品文件，已选压缩包和设置都还在。',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 22),
                  back,
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 76,
              height: 76,
              decoration: BoxDecoration(color: scheme.surfaceContainerHighest, shape: BoxShape.circle),
              child: Icon(Icons.stop_circle_outlined, size: 38, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 20),
            Text('已取消压缩', style: theme.textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(
              '没有保存半成品文件，已选压缩包和设置都还在',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 24),
            back,
          ],
        ),
      ),
    );
  }
}