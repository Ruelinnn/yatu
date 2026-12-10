import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../core/formats.dart';
import '../core/models.dart';
import '../core/preview_sampler.dart';
import '../core/target_compressor.dart';
import '../state/app_controller.dart';
import 'widgets/common.dart';

/// 压缩前预览：按当前设置抽样试压几张图，先看看效果和预计大小，再决定要不要开始。
class PrePreviewScreen extends StatefulWidget {
  const PrePreviewScreen({
    super.key,
    required this.controller,
    required this.item,
  });

  final AppController controller;
  final SelectedArchive item;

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
    _future = widget.controller.buildCompressionPreview(widget.item);
  }

  @override
  void dispose() {
    unawaited(widget.controller.clearCompressionPreviewCache());
    _pages.dispose();
    super.dispose();
  }

  /// 用大白话描述当前生效的压缩设置（和正式压缩完全一致）。
  String _describeOptions() {
    final c = widget.controller;
    if (c.readerOptimize) {
      return '阅读优化：统一基线 JPEG、长边 ≤ ${c.maxLongEdge ?? kReaderLongEdge}、画质 $kReaderQuality，不追求更小';
    }
    if (c.autoTarget) {
      return '自动压缩：长边 ≤ ${c.maxLongEdge ?? kAutoLongEdge}、画质 $kAutoQuality';
    }
    final target = formatTargetLabel(c.targetBytes);
    return c.sizeMode == SizeMode.perImage
        ? '指定大小：每张图片 ≤ $target'
        : '指定大小：整个压缩包 ≤ $target';
  }

  @override
  Widget build(BuildContext context) {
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
      body: FutureBuilder<PreviewReport>(
        future: _future,
        builder: (context, snapshot) {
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
        },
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
  });

  final PreviewReport report;
  final int sampled;
  final String optionText;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final before = report.archiveSize;
    final after = report.estimatedOutputBytes;
    final saved = before > 0 ? ((1 - after / before) * 100).round() : 0;
    final savedText = saved > 0 ? '省约 $saved%' : '大小基本不变';

    return Container(
      margin: const EdgeInsets.fromLTRB(20, 4, 20, 14),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(20),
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
  const _ItemInfoBar({required this.item});

  final PreviewItem item;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final sameDims =
        item.width == item.originalWidth && item.height == item.originalHeight;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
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