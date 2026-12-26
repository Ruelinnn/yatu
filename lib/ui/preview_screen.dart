import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../core/formats.dart';
import '../core/models.dart';
import '../services/task_runner.dart';
import '../state/app_controller.dart';
import '../theme/app_theme.dart';
import 'widgets/common.dart';
import 'widgets/desktop.dart';

/// 图片对比预览：压缩后 / 原图 / 并排，支持缩放看细节。
///
/// 手机端保留上下结构 + 双指缩放；电脑端使用“左图右信息”的桌面布局 + 滚轮缩放。
class PreviewScreen extends StatefulWidget {
  const PreviewScreen({
    super.key,
    required this.controller,
    required this.result,
    required this.image,
  });

  final AppController controller;
  final ArchiveResult result;
  final ImageResult image;

  @override
  State<PreviewScreen> createState() => _PreviewScreenState();
}

class _PreviewScreenState extends State<PreviewScreen> {
  late Future<Uint8ListPair> _future;
  int _mode = 0; // 0 压缩后 · 1 原图 · 2 并排

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    _future = widget.controller.loadPreview(widget.result, widget.image);
  }

  @override
  Widget build(BuildContext context) {
    final desktop = isDesktopPlatform(context);
    final body = FutureBuilder<Uint8ListPair>(
      future: _future,
      builder: _buildBody,
    );
    if (desktop) {
      return Scaffold(
        body: Column(
          children: [
            DesktopPageBar(
              title: '图片对比',
              subtitle: baseNameOf(widget.image.name),
              onBack: () => Navigator.of(context).maybePop(),
            ),
            Expanded(child: body),
          ],
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(
          baseNameOf(widget.image.name),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: body,
    );
  }

  Widget _buildBody(BuildContext context, AsyncSnapshot<Uint8ListPair> snapshot) {
    final scheme = Theme.of(context).colorScheme;
    if (snapshot.connectionState != ConnectionState.done) {
      return const Center(child: CircularProgressIndicator());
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
                '读取图片失败：${snapshot.error}',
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

    final pair = snapshot.data!;
    if (isDesktopPlatform(context)) {
      return _buildDesktopContent(context, pair);
    }
    return _buildMobileContent(context, pair);
  }

  // ------------------------------------------------------------------ 电脑端

  Widget _buildDesktopContent(BuildContext context, Uint8ListPair pair) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final image = widget.image;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1320),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(28, 22, 28, 22),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Container(
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainer,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: scheme.outlineVariant.withValues(alpha: 0.5),
                    ),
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
                              onSelectionChanged: (s) =>
                                  setState(() => _mode = s.first),
                            ),
                            const Spacer(),
                            Text(
                              '滚轮缩放 · 按住鼠标拖动平移',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Expanded(child: _buildViewer(pair)),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 24),
              SizedBox(
                width: 310,
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text('图片信息', style: theme.textTheme.titleSmall),
                              const SizedBox(height: 12),
                              _InfoBar(image: image, padding: EdgeInsets.zero),
                              const SizedBox(height: 8),
                              const Divider(),
                              const SizedBox(height: 10),
                              _MetaRow('文件名', baseNameOf(image.name)),
                              _MetaRow(
                                '大小',
                                '${formatBytes(image.originalBytes)} → ${formatBytes(image.compressedBytes)}',
                              ),
                              if (image.width != null && image.height != null) ...[
                                if (image.originalWidth != null &&
                                    image.originalHeight != null &&
                                    (image.originalWidth != image.width ||
                                        image.originalHeight != image.height))
                                  _MetaRow(
                                    '尺寸',
                                    '${image.originalWidth}×${image.originalHeight} → ${image.width}×${image.height}',
                                  )
                                else
                                  _MetaRow('尺寸', '${image.width}×${image.height}'),
                              ],
                              if (image.quality != null)
                                _MetaRow('质量', '${image.quality}'),
                              _MetaRow('输出格式', _formatLabel(image.outputFormat)),
                            ],
                          ),
                        ),
                      ),
                      if (image.skipped || !image.ok) ...[
                        const SizedBox(height: 14),
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: image.skipped
                                ? scheme.secondaryContainer
                                : scheme.errorContainer,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            image.skipped
                                ? '这张图原本已达标，没有重新编码，前后完全一致。'
                                : '这张图未能压缩，已原样保留在压缩包中；当前展示的是原样内容。',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: image.skipped
                                  ? scheme.onSecondaryContainer
                                  : scheme.onErrorContainer,
                              height: 1.5,
                            ),
                          ),
                        ),
                      ],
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

  // ------------------------------------------------------------------ 手机端

  Widget _buildMobileContent(BuildContext context, Uint8ListPair pair) {
    final scheme = Theme.of(context).colorScheme;
    final image = widget.image;
    return Column(
      children: [
        _InfoBar(image: image),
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
        if (image.skipped || !image.ok)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
            child: Text(
              image.skipped
                  ? '这张图原本已达标，没有重新编码，前后完全一致'
                  : '这张图未能压缩，已原样保留在压缩包中；下方展示的是原样内容',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: image.ok ? scheme.onSurfaceVariant : scheme.error,
                  ),
            ),
          ),
        const SizedBox(height: 12),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: Container(
                color: scheme.surfaceContainer,
                child: _buildViewer(pair),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Text(
            '双指缩放可放大对比细节',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
          ),
        ),
      ],
    );
  }

  Widget _buildViewer(Uint8ListPair pair) {
    if (_mode == 2) {
      Widget column(String label, Uint8List? bytes) {
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
              child: Text(
                label,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w700,
                    ),
              ),
            ),
            Expanded(child: _ZoomableImage(bytes: bytes)),
            const SizedBox(height: 10),
          ],
        );
      }

      return Row(
        children: [
          Expanded(child: column('原图', pair.original)),
          VerticalDivider(
            width: 1,
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
          Expanded(child: column('压缩后', pair.compressed)),
        ],
      );
    }
    return _ZoomableImage(bytes: _mode == 0 ? pair.compressed : pair.original);
  }

  static String _formatLabel(String format) {
    final f = format.toLowerCase();
    if (f == 'jpeg' || f == 'jpg') return 'JPEG';
    if (f.isEmpty) return '未知';
    return f.toUpperCase();
  }
}

class _MetaRow extends StatelessWidget {
  const _MetaRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 64,
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurface,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoBar extends StatelessWidget {
  const _InfoBar({
    required this.image,
    this.padding = const EdgeInsets.fromLTRB(20, 4, 20, 14),
  });

  final ImageResult image;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dims = image.width != null
        ? '${image.originalWidth ?? image.width}×${image.originalHeight ?? image.height}'
        : null;
    final outDims = image.width != null ? '${image.width}×${image.height}' : null;
    final quality = image.quality != null ? '质量 ${image.quality}' : null;

    return Padding(
      padding: padding,
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          InfoPill(
            '${formatBytes(image.originalBytes)} → ${formatBytes(image.compressedBytes)}',
            background: scheme.primaryContainer,
            foreground: scheme.onPrimaryContainer,
          ),
          if (dims != null && outDims != null && outDims != dims)
            InfoPill('$dims → $outDims')
          else if (outDims != null)
            InfoPill(outDims),
          if (quality != null) InfoPill(quality),
          if (image.ok && !image.skipped)
            InfoPill(
              '省 ${(image.savedRatio * 100).round()}%',
              background: scheme.secondaryContainer,
              foreground: scheme.onSecondaryContainer,
            ),
        ],
      ),
    );
  }
}

class _ZoomableImage extends StatelessWidget {
  const _ZoomableImage({required this.bytes});

  final Uint8List? bytes;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final data = bytes;
    if (data == null) {
      return Center(
        child: Text(
          '读不到这张图',
          style: TextStyle(color: scheme.onSurfaceVariant),
        ),
      );
    }
    return InteractiveViewer(
      minScale: 1,
      maxScale: 8,
      child: Center(
        child: Image.memory(
          data,
          fit: BoxFit.contain,
          gaplessPlayback: true,
          filterQuality: FilterQuality.medium,
        ),
      ),
    );
  }
}