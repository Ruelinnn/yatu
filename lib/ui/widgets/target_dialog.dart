import 'package:material_ui/material_ui.dart';

import '../../core/formats.dart';
import '../../state/app_controller.dart';

/// 设置页用：弹出“压缩目标”选择框（自动 / 各档位 / 自定义）。
Future<void> showTargetChoiceDialog(
  BuildContext context,
  AppController controller,
) async {
  // -1 表示自动，-2 表示自定义，其余是目标字节数。
  final picked = await showDialog<int>(
    context: context,
    builder: (ctx) {
      final scheme = Theme.of(ctx).colorScheme;
      Widget item(int value, String title, String subtitle, bool selected) {
        return SimpleDialogOption(
          onPressed: () => Navigator.of(ctx).pop(value),
          child: Row(
            children: [
              Icon(
                selected
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_off_rounded,
                size: 20,
                color: selected ? scheme.primary : scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: Theme.of(ctx).textTheme.titleSmall),
                    Text(
                      subtitle,
                      style: Theme.of(ctx).textTheme.bodySmall
                          ?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      }

      return SimpleDialog(
        title: const Text('压缩目标'),
        children: [
          item(-1, '自动（推荐）', '按清晰度标准自动压：长边 ≤ 1600、画质 82', controller.autoTarget),
          item(-3, '阅读优化（打开更快）', '旧包提速：统一基线 JPEG、长边 ≤ 1600，不压得更小', controller.readerOptimize),
          for (final preset in kPresetTargets)
            item(
              preset,
              formatTargetLabel(preset),
              '每张图片不超过 ${formatTargetLabel(preset)}',
              !controller.autoTarget &&
                  !controller.readerOptimize &&
                  controller.targetBytes == preset,
            ),
          item(
            -2,
            controller.isCustomTarget
                ? '自定义 · ${formatTargetLabel(controller.targetBytes)}'
                : '自定义…',
            '自己填大小（KB / MB）',
            controller.isCustomTarget,
          ),
        ],
      );
    },
  );
  if (picked == null) return;
  if (picked == -1) {
    controller.setAutoTarget(true);
  } else if (picked == -3) {
    controller.setReaderOptimize(true);
  } else if (picked == -2) {
    if (!context.mounted) return;
    await showCustomTargetDialog(context, controller);
  } else {
    controller.setTargetBytes(picked);
  }
}

/// 弹出“自定义目标大小”对话框；确定后写回 controller。
Future<void> showCustomTargetDialog(
  BuildContext context,
  AppController controller,
) async {
  final bytes = await showDialog<int>(
    context: context,
    builder: (_) => _CustomTargetDialog(
      initialBytes: controller.isCustomTarget
          ? controller.targetBytes
          : 800 * 1024,
    ),
  );
  if (bytes != null) controller.setTargetBytes(bytes);
}

class _CustomTargetDialog extends StatefulWidget {
  const _CustomTargetDialog({required this.initialBytes});

  final int initialBytes;

  @override
  State<_CustomTargetDialog> createState() => _CustomTargetDialogState();
}

class _CustomTargetDialogState extends State<_CustomTargetDialog> {
  late final TextEditingController _number;
  late bool _mega;
  String? _error;

  @override
  void initState() {
    super.initState();
    const mb = 1024 * 1024;
    final bytes = widget.initialBytes;
    if (bytes % mb == 0) {
      _mega = true;
      _number = TextEditingController(text: '${bytes ~/ mb}');
    } else {
      _mega = false;
      _number = TextEditingController(text: '${(bytes / 1024).round()}');
    }
  }

  @override
  void dispose() {
    _number.dispose();
    super.dispose();
  }

  void _submit() {
    final bytes = parseTargetBytes(_number.text, mega: _mega);
    if (bytes == null) {
      setState(() => _error = '请输入 1 KB ~ 4096 MB 之间的数字');
      return;
    }
    Navigator.of(context).pop(bytes);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: const Text('自定义目标大小'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '压缩后的目标大小（按首页“生效范围”作用于每张图片或整个压缩包）',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _number,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            decoration: InputDecoration(
              labelText: '数值',
              errorText: _error,
              suffixText: _mega ? 'MB' : 'KB',
            ),
          ),
          const SizedBox(height: 12),
          SegmentedButton<bool>(
            showSelectedIcon: false,
            expandedInsets: EdgeInsets.zero,
            segments: const [
              ButtonSegment(value: false, label: Text('KB')),
              ButtonSegment(value: true, label: Text('MB')),
            ],
            selected: {_mega},
            onSelectionChanged: (s) => setState(() => _mega = s.first),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (label, bytes) in const [
                ('800 KB', 800 * 1024),
                ('500 KB', 500 * 1024),
                ('300 KB', 300 * 1024),
              ])
                ActionChip(
                  label: Text(
                    label,
                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                  ),
                  onPressed: () {
                    setState(() {
                      _mega = false;
                      _number.text = '${bytes ~/ 1024}';
                      _error = null;
                    });
                  },
                ),
            ],
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(88, 44)),
          onPressed: _submit,
          child: const Text('确定'),
        ),
      ],
    );
  }
}