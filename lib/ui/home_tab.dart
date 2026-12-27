import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/formats.dart';
import '../core/models.dart';
import '../core/target_compressor.dart';
import '../state/app_controller.dart';
import '../theme/app_theme.dart';
import 'pre_preview_screen.dart';
import 'task_screen.dart';
import 'widgets/common.dart';
import 'widgets/target_dialog.dart';

/// 首页：选压缩包 → 选目标大小与范围 → 开始压缩。
class HomeTab extends StatelessWidget {
  const HomeTab({super.key, required this.controller});

  final AppController controller;

  String _targetHint() {
    if (controller.readerOptimize) {
      return '阅读优化：不追求更小，把旧包统一成基线 JPEG（长边 ≤ $kReaderLongEdge、去掉元数据），打开和翻页更快。';
    }
    if (controller.autoTarget) {
      return '自动（推荐）：不用猜大小。按清晰度自动压——长边 ≤ $kAutoLongEdge 像素、画质 $kAutoQuality。';
    }
    if (controller.sizeMode == SizeMode.perImage) {
      return '每张图片都不超过目标大小，尽量少损失画质。';
    }
    return '所有图片平分预算，让整个压缩包不超过目标大小。';
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          if (MediaQuery.sizeOf(context).width >= 1100) {
            return _buildWide(context);
          }
          return _buildNarrow(context);
        },
      ),
    );
  }

  /// 宽屏（电脑 / 平板横屏）：左右两栏——左边选文件，右边调压缩设置并开始。
  Widget _buildWide(BuildContext context) {
    final theme = Theme.of(context);
    final running = controller.status == TaskStatus.running;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(40, 36, 40, 48),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1120),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 5,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const _Header(),
                    const SizedBox(height: 16),
                    _StepGuide(controller: controller),
                    const SizedBox(height: 20),
                    _ArchivePicker(controller: controller),
                    const SizedBox(height: 24),
                    _EstimateCard(controller: controller),
                  ],
                ),
              ),
              const SizedBox(width: 32),
              Expanded(
                flex: 6,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SectionLabel('压缩目标'),
                    const SizedBox(height: 10),
                    _TargetPicker(controller: controller),
                    const SizedBox(height: 10),
                    _HintText(_targetHint()),
                    const SizedBox(height: 16),
                    const SectionLabel('内容类型'),
                    const SizedBox(height: 8),
                    _PresetPicker(controller: controller),
                    if (!controller.autoTarget && !controller.readerOptimize) ...[
                      const SizedBox(height: 20),
                      const SectionLabel('生效范围'),
                      const SizedBox(height: 10),
                      _SizeModePicker(controller: controller),
                    ],
                    const SizedBox(height: 20),
                    _AdvancedPanel(controller: controller),
                    const SizedBox(height: 24),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: SizedBox(
                        width: 260,
                        child: FilledButton.icon(
                          onPressed: controller.canStart && !running
                              ? () => _openTask(context)
                              : null,
                          icon: const Icon(Icons.bolt_rounded),
                          label: Text(
                            controller.readyCount > 1
                                ? '开始压缩（${controller.readyCount} 个压缩包）'
                                : '开始压缩',
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        '文件只在本机处理，不上传网络',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 窄屏（手机）：原来的单列布局。
  Widget _buildNarrow(BuildContext context) {
    final running = controller.status == TaskStatus.running;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 36),
      children: [
        const _Header(),
        const SizedBox(height: 16),
        _StepGuide(controller: controller),
        const SizedBox(height: 16),
        _ArchivePicker(controller: controller),
        const SizedBox(height: 28),
        const SectionLabel('压缩目标'),
        const SizedBox(height: 10),
        _TargetPicker(controller: controller),
        const SizedBox(height: 10),
        _HintText(_targetHint()),
        const SizedBox(height: 16),
        const SectionLabel('内容类型'),
        const SizedBox(height: 8),
        _PresetPicker(controller: controller),
        if (!controller.autoTarget && !controller.readerOptimize) ...[
          const SizedBox(height: 24),
          const SectionLabel('生效范围'),
          const SizedBox(height: 10),
          _SizeModePicker(controller: controller),
        ],
        const SizedBox(height: 24),
        _AdvancedPanel(controller: controller),
        const SizedBox(height: 24),
        _EstimateCard(controller: controller),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: controller.canStart && !running
              ? () => _openTask(context)
              : null,
          icon: const Icon(Icons.bolt_rounded),
          label: Text(
            controller.readyCount > 1
                ? '开始压缩（${controller.readyCount} 个压缩包）'
                : '开始压缩',
          ),
        ),
        const SizedBox(height: 12),
        Center(
          child: Text(
            '文件只在本机处理，不上传网络',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
          ),
        ),
      ],
    );
  }

  void _openTask(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => TaskScreen(controller: controller)),
    );
    controller.start();
  }
}

class _Header extends StatelessWidget {
  const _Header();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('压图', style: theme.textTheme.headlineMedium),
              const SizedBox(height: 2),
              Text(
                '把压缩包里的图片压到指定大小',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(
            color: scheme.primaryContainer,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Icon(
            Icons.photo_size_select_large_rounded,
            color: scheme.onPrimaryContainer,
            size: 28,
          ),
        ),
      ],
    );
  }
}

/// 顶部三步引导：让第一次使用的用户知道当前做到哪一步、下一步该做什么。
class _StepGuide extends StatelessWidget {
  const _StepGuide({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final hasArchive = controller.selected.isNotEmpty;
    final hasReady = controller.readyCount > 0;
    // 步骤状态：0 表示尚未选到可用压缩包，1 表示已选好压缩包、正在选择目标。
    final active = !hasReady ? 0 : (hasArchive ? 1 : 0);

    Widget step(int index, String label) {
      final done = index < active;
      final isActive = index == active;
      final bg = isActive
          ? scheme.primary
          : done
              ? scheme.secondaryContainer
              : scheme.surfaceContainerHighest;
      final fg = isActive
          ? scheme.onPrimary
          : done
              ? scheme.onSecondaryContainer
              : scheme.onSurfaceVariant;
      return Expanded(
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 22,
              height: 22,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
              child: done
                  ? Icon(Icons.check_rounded, size: 14, color: fg)
                  : Text(
                      '${index + 1}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: fg,
                      ),
                    ),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: isActive ? scheme.onSurface : scheme.onSurfaceVariant,
                  fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Row(
        children: [
          step(0, hasReady ? '选压缩包' : '先选压缩包'),
          _StepArrow(done: hasReady),
          step(1, '再选目标'),
          _StepArrow(done: hasReady && controller.canStart),
          step(2, '完成压缩'),
        ],
      ),
    );
  }
}

class _StepArrow extends StatelessWidget {
  const _StepArrow({required this.done});

  final bool done;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Icon(
        Icons.chevron_right_rounded,
        size: 18,
        color: done ? scheme.primary : scheme.outlineVariant,
      ),
    );
  }
}

/// 选压缩包：未选时是一个大号“选择压缩包”卡片；已选时列出清单（超过 3 个自动折叠）。
class _ArchivePicker extends StatefulWidget {
  const _ArchivePicker({required this.controller});

  final AppController controller;

  @override
  State<_ArchivePicker> createState() => _ArchivePickerState();
}

class _ArchivePickerState extends State<_ArchivePicker> {
  static const int _collapsedCount = 3;
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final scheme = Theme.of(context).colorScheme;
    final selected = controller.selected;
    final collapsed = !_expanded && selected.length > _collapsedCount;
    final visible =
        collapsed ? selected.sublist(0, _collapsedCount) : selected;

    if (selected.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildPickerCard(context, controller, scheme),
          _PickNotice(controller: controller),
        ],
      );
    }

    return Column(
      children: [
        for (final item in visible)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _SelectedTile(item: item, controller: controller),
          ),
        if (selected.length > _collapsedCount)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: TextButton.icon(
              onPressed: () => setState(() => _expanded = !_expanded),
              icon: Icon(
                _expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
              ),
              label: Text(
                _expanded
                    ? '收起清单'
                    : '展开其余 ${selected.length - _collapsedCount} 个压缩包（共 ${selected.length} 个）',
              ),
            ),
          ),
        if (controller.skippedByMinSizeCount > 0)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              '${controller.skippedByMinSizeCount} 个压缩包小于 ${formatBytes(controller.minSkipBytes)}，本次将跳过不压（可在「设置 → 输出设置」调整）',
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
          ),
        Row(
          children: [
            if (MediaQuery.sizeOf(context).width >= kTwoColumnBreakpoint)
              OutlinedButton.icon(
                onPressed: controller.scanning ? null : controller.pickArchives,
                icon: const Icon(Icons.add_rounded),
                label: const Text('继续添加'),
              )
            else
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: controller.scanning ? null : controller.pickArchives,
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('继续添加'),
                ),
              ),
            if (controller.scanning) ...[
              const SizedBox(width: 12),
              const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              ),
            ],
          ],
        ),
        _PickNotice(controller: controller),
      ],
    );
  }

  Widget _buildPickerCard(
    BuildContext context,
    AppController controller,
    ColorScheme scheme,
  ) {
    final desktop = isDesktopPlatform(context);
    final radius = desktop ? 12.0 : 28.0;
    return Material(
      color: scheme.primaryContainer,
      borderRadius: BorderRadius.circular(radius),
      child: InkWell(
        borderRadius: BorderRadius.circular(radius),
        onTap: controller.pickArchives,
        child: Padding(
          padding: EdgeInsets.all(desktop ? 16 : 20),
          child: Row(
            children: [
              Container(
                width: desktop ? 44 : 56,
                height: desktop ? 44 : 56,
                decoration: BoxDecoration(
                  color: scheme.primary,
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.add_rounded,
                    color: scheme.onPrimary, size: desktop ? 24 : 30),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '选择压缩包',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            color: scheme.onPrimaryContainer,
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '支持 .zip / .cbz / .7z / .cb7，可一次多选（批量）',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: scheme.onPrimaryContainer
                                .withValues(alpha: 0.8),
                          ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: scheme.onPrimaryContainer),
            ],
          ),
        ),
      ),
    );
  }
}

/// 选完压缩包后的提示条：说明某个包没有被加入的原因（格式不支持、重复选择、读取失败等）。
class _PickNotice extends StatelessWidget {
  const _PickNotice({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final notice = controller.pickNotice;
    if (notice == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final desktop = isDesktopPlatform(context);
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Material(
        color: scheme.errorContainer,
        borderRadius: BorderRadius.circular(desktop ? 10 : 18),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(
                  Icons.info_outline_rounded,
                  size: 20,
                  color: scheme.onErrorContainer,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    notice,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onErrorContainer,
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ),
              ),
              TextButton(
                onPressed: controller.clearPickNotice,
                child: const Text('知道了'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SelectedTile extends StatelessWidget {
  const _SelectedTile({required this.item, required this.controller});

  final SelectedArchive item;
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final failed = item.error != null;
    final summary = item.summary;

    final String subtitle;
    if (failed) {
      subtitle = item.error!;
    } else if (summary == null) {
      subtitle = '${formatBytes(item.size)} · 正在读取…';
    } else {
      subtitle =
          '${formatBytes(item.size)} · ${summary.imageCount} 张图片（原图共 ${formatBytes(summary.totalImageBytes)}）'
          '${item.detectedContent == ArchiveContentKind.comic ? ' · 自动识别为漫画' : ''}'
          '${item.is7z ? ' · 7z，压缩时自动转成 zip' : ''}'
          '${controller.isBelowMinSize(item) ? ' · 小于 ${formatBytes(controller.minSkipBytes)}，跳过不压' : ''}';
    }

    return Card(
      color: failed ? scheme.errorContainer.withValues(alpha: 0.45) : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: failed ? scheme.errorContainer : scheme.secondaryContainer,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(
                failed ? Icons.error_outline_rounded : Icons.folder_zip_rounded,
                color: failed ? scheme.onErrorContainer : scheme.onSecondaryContainer,
                size: 24,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: failed ? scheme.error : scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            TextButton.icon(
              onPressed: item.ready && controller.status != TaskStatus.running
                  ? () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => PrePreviewScreen(
                            controller: controller,
                            item: item,
                          ),
                        ),
                      )
                  : null,
              icon: const Icon(Icons.visibility_outlined, size: 18),
              label: const Text('预览'),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 40),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
              ),
            ),
            IconButton(
              tooltip: '移除',
              onPressed: controller.status == TaskStatus.running
                  ? null
                  : () => controller.removeSelected(item),
              icon: const Icon(Icons.close_rounded),
            ),
          ],
        ),
      ),
    );
  }
}

/// 目标选择 Chip 的文字样式（文字颜色由 Material 3 按选中状态自动处理）。
const TextStyle _kChipLabel = TextStyle(fontWeight: FontWeight.w600, fontSize: 14);

class _PresetPicker extends StatelessWidget {
  const _PresetPicker({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final preset in ContentPreset.values)
              ChoiceChip(
                label: Text(contentPresetLabel(preset)),
                selected: controller.contentPreset == preset,
                onSelected: (_) => controller.setContentPreset(preset),
              ),
          ],
        ),
        const SizedBox(height: 6),
        _HintText(contentPresetHint(controller.contentPreset)),
      ],
    );
  }
}

class _TargetPicker extends StatelessWidget {
  const _TargetPicker({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final modeIconColor = controller.autoTarget || controller.readerOptimize
        ? scheme.onSecondaryContainer
        : scheme.onSurfaceVariant;
    final manual = !controller.autoTarget && !controller.readerOptimize;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 第一组：不指定具体字节数，按固定标准处理。
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ChoiceChip(
              avatar: Icon(Icons.auto_awesome_rounded, size: 18, color: modeIconColor),
              label: const Text('自动', style: _kChipLabel),
              selected: controller.autoTarget,
              onSelected: (_) => controller.setAutoTarget(true),
            ),
            ChoiceChip(
              avatar: Icon(Icons.speed_rounded, size: 18, color: modeIconColor),
              label: const Text('阅读优化', style: _kChipLabel),
              selected: controller.readerOptimize,
              onSelected: (_) => controller.setReaderOptimize(true),
            ),
          ],
        ),
        const SizedBox(height: 14),
        // 第二组：指定目标大小（作用于每张图或整个压缩包）。
        Text(
          '指定大小',
          style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final preset in kPresetTargets)
              ChoiceChip(
                label: Text(formatTargetLabel(preset), style: _kChipLabel),
                selected: manual && controller.targetBytes == preset,
                onSelected: (_) => controller.setTargetBytes(preset),
              ),
            ChoiceChip(
              label: Text(
                controller.isCustomTarget
                    ? '自定义 · ${formatTargetLabel(controller.targetBytes)}'
                    : '自定义',
                style: _kChipLabel,
              ),
              selected: controller.isCustomTarget,
              onSelected: (_) => showCustomTargetDialog(context, controller),
            ),
          ],
        ),
      ],
    );
  }
}

class _SizeModePicker extends StatelessWidget {
  const _SizeModePicker({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return SegmentedButton<SizeMode>(
      showSelectedIcon: false,
      expandedInsets: EdgeInsets.zero,
      segments: const [
        ButtonSegment(
          value: SizeMode.perImage,
          icon: Icon(Icons.photo_outlined, size: 18),
          label: Text('每张图片'),
        ),
        ButtonSegment(
          value: SizeMode.totalArchive,
          icon: Icon(Icons.folder_zip_outlined, size: 18),
          label: Text('整个压缩包'),
        ),
      ],
      selected: {controller.sizeMode},
      onSelectionChanged: (selection) => controller.setSizeMode(selection.first),
    );
  }
}

/// 高级选项：输出格式、最大长边。
class _AdvancedPanel extends StatelessWidget {
  const _AdvancedPanel({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final formatLabel = switch (controller.format) {
      OutputFormat.auto => '自动',
      OutputFormat.jpeg => 'JPEG',
      OutputFormat.png => 'PNG',
    };
    final edgeLabel =
        controller.maxLongEdge == null ? '长边自动' : '长边 ≤ ${controller.maxLongEdge}';
    final archiveLabel = switch (controller.outputArchive) {
      OutputArchive.follow => '跟原名',
      OutputArchive.zip => 'zip',
      OutputArchive.cbz => 'cbz',
    };

    return Card(
      child: Theme(
        data: theme.copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: const EdgeInsets.symmetric(horizontal: 16),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          leading: Icon(Icons.tune_rounded, color: scheme.onSurfaceVariant),
          title: Text('高级选项', style: theme.textTheme.titleMedium),
          subtitle: Text(
            '$archiveLabel · $formatLabel · $edgeLabel',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          children: [
            _OptionBlock(
              label: '输出格式',
              child: SegmentedButton<OutputFormat>(
                showSelectedIcon: false,
                expandedInsets: EdgeInsets.zero,
                segments: const [
                  ButtonSegment(value: OutputFormat.auto, label: Text('自动')),
                  ButtonSegment(value: OutputFormat.jpeg, label: Text('JPEG')),
                  ButtonSegment(value: OutputFormat.png, label: Text('PNG')),
                ],
                selected: {controller.format},
                onSelectionChanged: (s) => controller.setFormat(s.first),
              ),
            ),
            const SizedBox(height: 4),
            _HintText('自动：不透明图片转 JPEG；带透明像素的保留 PNG。GIF 和说明文件原样保留。'),
            const SizedBox(height: 16),
            _OptionBlock(
              label: '最大长边',
              child: SegmentedButton<int>(
                showSelectedIcon: false,
                expandedInsets: EdgeInsets.zero,
                segments: const [
                  ButtonSegment(value: 0, label: Text('自动')),
                  ButtonSegment(value: 4096, label: Text('4096')),
                  ButtonSegment(value: 2560, label: Text('2560')),
                  ButtonSegment(value: 1920, label: Text('1920')),
                ],
                selected: {controller.maxLongEdge ?? 0},
                onSelectionChanged: (s) =>
                    controller.setMaxLongEdge(s.first == 0 ? null : s.first),
              ),
            ),
            const SizedBox(height: 4),
            _HintText('自动（推荐，不用管）：自动模式 / 阅读优化下长边压到 1600 像素（手机屏幕看着够清晰、体积更小）；漫画遇到高清原页（原图长边 ≥ 2400）会保留到 2560，线条不糊；指定大小模式下不限制尺寸，只降画质。'
                '选了具体数字，就强制把长边压到不超过它。'),
            const SizedBox(height: 16),
            _OptionBlock(
              label: '压缩包格式',
              child: SegmentedButton<OutputArchive>(
                showSelectedIcon: false,
                expandedInsets: EdgeInsets.zero,
                segments: const [
                  ButtonSegment(value: OutputArchive.follow, label: Text('跟原名')),
                  ButtonSegment(value: OutputArchive.zip, label: Text('zip')),
                  ButtonSegment(value: OutputArchive.cbz, label: Text('cbz')),
                ],
                selected: {controller.outputArchive},
                onSelectionChanged: (s) => controller.setOutputArchive(s.first),
              ),
            ),
            const SizedBox(height: 4),
            _HintText('决定压完之后的文件叫什么：跟原名 = zip 压出 zip、cbz 压出 cbz，7z / cb7 一律转成 zip；'
                '也可以全部统一成 zip 或 cbz（两者内容一样，cbz 是漫画软件认的后缀）。'),
          ],
        ),
      ),
    );
  }
}

class _OptionBlock extends StatelessWidget {
  const _OptionBlock({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
        ),
        const SizedBox(height: 8),
        child,
      ],
    );
  }
}

class _HintText extends StatelessWidget {
  const _HintText(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Text(
        text,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          height: 1.4,
        ),
      ),
    );
  }
}

/// 选好压缩包后，给出“原图多大 → 预计压到多大”的直观预估。
class _EstimateCard extends StatelessWidget {
  const _EstimateCard({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    var images = 0;
    var originalBytes = 0;
    for (final item in controller.selected) {
      final summary = item.summary;
      if (item.ready && !controller.isBelowMinSize(item) && summary != null) {
        images += summary.imageCount;
        originalBytes += summary.totalImageBytes;
      }
    }
    if (images == 0) return const SizedBox.shrink();

    if (controller.readerOptimize) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          children: [
            Icon(Icons.speed_rounded, size: 20, color: scheme.primary),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '共 $images 张图片 · 原图 ${formatBytes(originalBytes)}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '阅读优化：体积与原图大致相当，重点是打开更快、翻页更顺',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    if (controller.autoTarget) {
      // 自动模式：按经验压缩比（漫画页通常能到原来的 1/5～1/10，这里取偏保守的 30%）估算。
      final estimate = (originalBytes * 0.3).round();
      final savedPercent = originalBytes <= 0
          ? 0
          : ((1 - estimate / originalBytes) * 100).round();
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          children: [
            Icon(Icons.auto_awesome_outlined, size: 20, color: scheme.primary),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '共 $images 张图片 · 原图 ${formatBytes(originalBytes)}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '自动压缩：预计约 ${formatBytes(estimate)}（通常能省 $savedPercent% 以上）',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final target = controller.targetBytes;
    final estimate = controller.sizeMode == SizeMode.perImage
        ? math.min(originalBytes, images * target)
        : math.min(originalBytes, target);
    final savedPercent = originalBytes <= 0
        ? 0
        : ((1 - estimate / originalBytes) * 100).round();

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          Icon(Icons.auto_awesome_outlined, size: 20, color: scheme.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '共 $images 张图片 · 原图 ${formatBytes(originalBytes)}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '预计压缩后不超过 ${formatBytes(estimate)}${savedPercent > 0 ? '（约省 $savedPercent%）' : ''}',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (controller.sizeMode == SizeMode.totalArchive)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      '整包模式会把预算平摊到 $images 张图上，平均每张约 ${formatBytes(math.max(1, estimate ~/ images))}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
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
}
