import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../core/formats.dart';
import '../core/models.dart';
import '../services/task_runner.dart';
import '../state/app_controller.dart';
import 'widgets/common.dart';

/// 图片对比预览：压缩后 / 原图 / 并排，支持双指缩放看细节。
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
    final scheme = Theme.of(context).colorScheme;
    final image = widget.image;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          baseNameOf(image.name),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: FutureBuilder<Uint8ListPair>(
        future: _future,
        builder: (context, snapshot) {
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
        },
      ),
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
}

class _InfoBar extends StatelessWidget {
  const _InfoBar({required this.image});

  final ImageResult image;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dims = image.width != null
        ? '${image.originalWidth ?? image.width}×${image.originalHeight ?? image.height}'
        : null;
    final outDims = image.width != null ? '${image.width}×${image.height}' : null;
    final quality = image.quality != null ? '质量 ${image.quality}' : null;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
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