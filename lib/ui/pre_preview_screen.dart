import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../core/formats.dart';
import '../core/models.dart';
import '../core/preview_sampler.dart';
import '../core/target_compressor.dart';
import '../state/app_controller.dart';
import '../theme/app_theme.dart';
import 'widgets/common.dart';
import 'widgets/desktop.dart';

/// 压缩前预览：按当前设置抽样试压几张图，先看看效果和预计大小，再决定要不要开始。
///
/// - 手机：上下结构 + 左右滑动换一张（PageView）。
/// - 电脑：左侧大图 + 右侧抽样列表，点击列表 / 上一张、下一张按钮 / 键盘方向键换图，
///   不响应左右拖动换图，避免把手机手势照搬到电脑上。
class PrePreviewScreen extends StatefulWidget {
  const PrePreviewScreen({
    super.key,
    required this.controller,
    required this.item,
    this.previewLoader,
  });

  final AppController controller;
  final SelectedArchive item;

  /// 仅测试用：替换真实的抽样试压数据源；正常运行时为 null。
  final Future<PreviewReport> Function(SelectedArchive item)? previewLoader;

  @override
  State<PrePreviewScreen> createState() => _PrePreviewScreenState();
}

class _PrePreviewScreenState extends State<PrePreviewScreen> {
  late Future<PreviewReport> _future;
  final PageController _pages = PageController();
  int _index = 0;
  int _mode = 0; // 0 压缩后 · 1 原图 · 2 并排

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    final loader = widget.previewLoader ?? widget.controller.buildCompressionPreview;
    _future = loader(widget.item);
  }

  @override
  void dispose() {
    unawaited(widget.controller.clearCompressionPreviewCache());
    _pages.dispose();
    super.dispose();
  }

  void _goTo(int index, int count) {
    if (count <= 0) return;
    final next = index.clamp(0, count - 1);
    if (next == _index) return;
    setState(() => _index = next);
  }

  /// 用大白话描述当前生效的压缩设置（和正式压缩完全一致，包含自动识别结果）。
  String _describeOptions() {
    final eff = widget.controller.effectiveOptionsFor(widget.item);
    if (eff.readerOptimize) {
      return '阅读优化：统一基线 JPEG、长边 ≤ ${eff.maxLongEdge ?? kReaderLongEdge}、画质 $kReaderQuality，不追求更小';
    }
    if (eff.comicBrowseOptimize && eff.preset == ContentPreset.comic) {
      final manual = eff.maxLongEdge;
      final capLabel = manual == null
          ? '$kComicAutoLongEdge（高清原页 $kComicHiResLongEdge）'
          : '${manual > kComicHiResLongEdge ? kComicHiResLongEdge : manual}';
      final detected = widget.item.detectedContent == ArchiveContentKind.comic &&
          widget.controller.contentPreset != ContentPreset.comic
          ? '自动识别为漫画，'
          : '';
      final base =
          '$detected漫画浏览优化：基线 JPEG 4:2:0、长边 ≤ $capLabel、画质 $kComicAutoQuality';
      if (eff.autoTarget) return base;
      final target = formatTargetLabel(eff.targetBytes);
      return eff.sizeMode == SizeMode.perImage
          ? '$base；每张不超过 $target'
          : '$base；整个压缩包不超过 $target';
    }
    if (eff.autoTarget) {
      final cap = eff.maxLongEdge ?? TargetCompressor.autoLongEdgeFor(eff.preset);
      final quality = TargetCompressor.autoQualityFor(eff.preset);
      return '自动压缩：长边 ≤ $cap、画质 $quality';
    }
    final target = formatTargetLabel(eff.targetBytes);
    return eff.sizeMode == SizeMode.perImage
        ? '指定大小：每张图片 ≤ $target'
        : '指定大小：整个压缩包 ≤ $target';
  }

  @override
  Widget build(BuildContext context) {
    final desktop = isDesktopPlatform(context);
    final body = FutureBuilder<PreviewReport>(
      future: _future,
      builder: _buildBody,
    );

    if (desktop) {
      return Scaffold(
        body: Column(
          children: [
            DesktopPageBar(
              title: '压缩前预览',
              subtitle: widget.item.name,
              onBack: () => Navigator.of(context).maybePop(),
            ),
            Expanded(child: body),
          ],
        ),
      );
    }

    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('压缩前预览'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(22),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                widget.item.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
              ),
            ),
          ),
        ),
      ),
      body: body,
    );
  }

  Widget _buildBody(BuildContext context, AsyncSnapshot<PreviewReport> snapshot) {
    final scheme = Theme.of(context).colorScheme;
    if (snapshot.connectionState != ConnectionState.done) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 16),
              Text(
                '正在抽样试压几张图片，看看压缩效果…',
                textAlign: TextAlign.center,
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      );
    }
    if (snapshot.hasError) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.broken_image_outlined,
                  size: 44, color: scheme.onSurfaceVariant),
              const SizedBox(height: 12),
              Text(
                '预览失败：${snapshot.error}',
                textAlign: TextAlign.center,
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
              OutlinedButton(
                onPressed: () => setState(_load),
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }

    final report = snapshot.data!;
    final items = report.items;
    if (items.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            '抽出来的图片都试压失败了，无法预览。可以直接开始压缩，失败时会保留原图。',
            textAlign: TextAlign.center,
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
        ),
      );
    }
    if (_index >= items.length) _index = items.length - 1;
    final item = items[_index];

    if (isDesktopPlatform(context)) {
      return _buildDesktopContent(context, report, items, item);
    }
    return _buildMobileContent(context, report, items, item);
  }

  // ------------------------------------------------------------------ 电脑端

  Widget _buildDesktopContent(
    BuildContext context,
    PreviewReport report,
    List<PreviewItem> items,
    PreviewItem item,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
            _goTo(_index - 1, items.length),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
            _goTo(_index + 1, items.length),
      },
      child: Focus(
        autofocus: true,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1360),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(28, 22, 28, 22),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: _buildDesktopViewerPane(context, items, item)),
                  const SizedBox(width: 24),
                  SizedBox(
                    width: 330,
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _EstimateHeader(
                            report: report,
                            sampled: items.length,
                            optionText: _describeOptions(),
                            margin: EdgeInsets.zero,
                          ),
                          const SizedBox(height: 16),
                          _ItemInfoBar(item: item, padding: EdgeInsets.zero),
                          const SizedBox(height: 16),
                          Text('抽样图片', style: theme.textTheme.titleSmall),
                          const SizedBox(height: 8),
                          Card(
                            child: Column(
                              children: [
                                for (var i = 0; i < items.length; i++)
                                  _SampleRow(
                                    item: items[i],
                                    index: i,
                                    selected: i == _index,
                                    onTap: () => _goTo(i, items.length),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 14),
                          Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: scheme.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              '这是按当前设置抽样试压的效果，正式压缩会用同样的设置处理全部 ${report.imageCount} 张图。\n\n'
                              '点击右侧列表，或按键盘 ← → 键换图；图片区域可用滚轮缩放、按住鼠标拖动查看细节。',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                                height: 1.55,
                              ),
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
        ),
      ),
    );
  }

  Widget _buildDesktopViewerPane(
    BuildContext context,
    List<PreviewItem> items,
    PreviewItem item,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Column(
        children: [
          Container(
            height: 56,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLow,
              border: Border(
                bottom: BorderSide(
                  color: scheme.outlineVariant.withValues(alpha: 0.5),
                ),
              ),
            ),
            child: Row(
              children: [
                SegmentedButton<int>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 0, label: Text('压缩后')),
                    ButtonSegment(value: 1, label: Text('原图')),
                    ButtonSegment(value: 2, label: Text('并排对比')),
                  ],
                  selected: {_mode},
                  onSelectionChanged: (s) => setState(() => _mode = s.first),
                ),
                const Spacer(),
                Text(
                  '第 ${_index + 1} / ${items.length} 张',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  tooltip: '上一张（←）',
                  onPressed: _index > 0
                      ? () => _goTo(_index - 1, items.length)
                      : null,
                  icon: const Icon(Icons.chevron_left_rounded),
                ),
                IconButton(
                  tooltip: '下一张（→）',
                  onPressed: _index < items.length - 1
                      ? () => _goTo(_index + 1, items.length)
                      : null,
                  icon: const Icon(Icons.chevron_right_rounded),
                ),
              ],
            ),
          ),
          Expanded(child: _Viewer(item: item, mode: _mode)),
          Container(
            height: 34,
            alignment: Alignment.center,
            color: scheme.surfaceContainerLow,
            child: Text(
              '滚轮缩放 · 按住鼠标拖动平移',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------------ 手机端

  Widget _buildMobileContent(
    BuildContext context,
    PreviewReport report,
    List<PreviewItem> items,
    PreviewItem item,
  ) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        _EstimateHeader(
          report: report,
          sampled: items.length,
          optionText: _describeOptions(),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: SegmentedButton<int>(
            showSelectedIcon: false,
            expandedInsets: EdgeInsets.zero,
            segments: const [
              ButtonSegment(value: 0, label: Text('压缩后')),
              ButtonSegment(value: 1, label: Text('原图')),
              ButtonSegment(value: 2, label: Text('并排对比')),
            ],
            selected: {_mode},
            onSelectionChanged: (s) => setState(() => _mode = s.first),
          ),
        ),
        const SizedBox(height: 10),
        _ItemInfoBar(item: item),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: Container(
                color: scheme.surfaceContainer,
                child: PageView.builder(
                  controller: _pages,
                  itemCount: items.length,
                  onPageChanged: (i) => setState(() => _index = i),
                  itemBuilder: (context, i) => _Viewer(
                    item: items[i],
                    mode: _mode,
                  ),
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Text(
            '第 ${_index + 1} / ${items.length} 张 · 左右滑动换一张 · 双指缩放看细节',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
          child: Text(
            '这是按当前设置抽样试压的效果，正式压缩会用同样的设置处理全部 ${report.imageCount} 张图。',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
          ),
        ),
      ],
    );
  }
}

/// 电脑端右侧抽样列表的一行：点一下切换到对应图片。
class _SampleRow extends StatelessWidget {
  const _SampleRow({
    required this.item,
    required this.index,
    required this.selected,
    required this.onTap,
  });

  final PreviewItem item;
  final int index;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fg = selected ? scheme.onSecondaryContainer : scheme.onSurface;
    return Material(
      color: selected ? scheme.secondaryContainer : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Row(
            children: [
              SizedBox(
                width: 24,
                child: Text(
                  '${index + 1}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: fg,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      baseNameOf(item.name),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: fg,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${formatBytes(item.originalBytes)} → ${formatBytes(item.compressedBytes)}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: fg.withValues(alpha: 0.75),
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
              if (selected)
                Icon(Icons.chevron_right_rounded,
                    size: 18, color: scheme.onSecondaryContainer),
            ],
          ),
        ),
      ),
    );
  }
}

/// 顶部预估卡片：预计整包压到多大、省多少。
class _EstimateHeader extends StatelessWidget {
  const _EstimateHeader({
    required this.report,
    required this.sampled,
    required this.optionText,
    this.margin = const EdgeInsets.fromLTRB(20, 4, 20, 14),
  });

  final PreviewReport report;
  final int sampled;
  final String optionText;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final before = report.archiveSize;
    final after = report.estimatedOutputBytes;
    final saved = before > 0 ? ((1 - after / before) * 100).round() : 0;
    final savedText = saved > 0 ? '省约 $saved%' : '大小基本不变';
    final desktop = isDesktopPlatform(context);

    return Container(
      margin: margin,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(desktop ? 12 : 20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.visibility_outlined, size: 20, color: scheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '当前设置：$optionText',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '抽样试压 $sampled 张：整包 ${formatBytes(before)} → 预计约 ${formatBytes(after)}（$savedText）',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          if (report.failedCount > 0) ...[
            const SizedBox(height: 4),
            Text(
              '抽样里有 ${report.failedCount} 张试压失败，正式压缩时这些图会原样保留',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.error,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 当前这张图的数据标签：大小变化、尺寸变化、画质。
class _ItemInfoBar extends StatelessWidget {
  const _ItemInfoBar({
    required this.item,
    this.padding = const EdgeInsets.fromLTRB(20, 0, 20, 6),
  });

  final PreviewItem item;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final sameDims =
        item.width == item.originalWidth && item.height == item.originalHeight;
    return Padding(
      padding: padding,
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          InfoPill(
            '${formatBytes(item.originalBytes)} → ${formatBytes(item.compressedBytes)}',
            background: scheme.primaryContainer,
            foreground: scheme.onPrimaryContainer,
          ),
          InfoPill(
            sameDims
                ? '${item.width}×${item.height}'
                : '${item.originalWidth}×${item.originalHeight} → ${item.width}×${item.height}',
          ),
          if (item.quality != null) InfoPill('质量 ${item.quality}'),
          if (item.skipped)
            InfoPill(
              '已达标，原样保留',
              background: scheme.secondaryContainer,
              foreground: scheme.onSecondaryContainer,
            )
          else
            InfoPill(
              item.savedRatio >= 0
                  ? '省 ${(item.savedRatio * 100).round()}%'
                  : '大了 ${(-item.savedRatio * 100).round()}%',
              background: scheme.secondaryContainer,
              foreground: scheme.onSecondaryContainer,
            ),
        ],
      ),
    );
  }
}

/// 单张图的查看区域：压缩后 / 原图 / 并排。
class _Viewer extends StatelessWidget {
  const _Viewer({required this.item, required this.mode});

  final PreviewItem item;
  final int mode;

  @override
  Widget build(BuildContext context) {
    if (mode == 2) {
      return Row(
        children: [
          Expanded(child: _ZoomableFile(path: item.compressedPath)),
          VerticalDivider(
            width: 1,
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
          Expanded(child: _ZoomableFile(path: item.originalPath)),
        ],
      );
    }
    return _ZoomableFile(
      path: mode == 0 ? item.compressedPath : item.originalPath,
    );
  }
}

class _ZoomableFile extends StatelessWidget {
  const _ZoomableFile({required this.path});

  final String path;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InteractiveViewer(
      minScale: 1,
      maxScale: 8,
      child: Center(
        child: Image.file(
          File(path),
          fit: BoxFit.contain,
          gaplessPlayback: true,
          filterQuality: FilterQuality.medium,
          errorBuilder: (_, _, _) => Text(
            '读不到这张图',
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
        ),
      ),
    );
  }
}