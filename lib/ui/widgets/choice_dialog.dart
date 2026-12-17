import 'package:material_ui/material_ui.dart';

/// 单选对话框的一个选项。
class ChoiceOption<T> {
  const ChoiceOption(this.value, this.label, {this.description});

  final T value;
  final String label;
  final String? description;
}

/// 通用的单选对话框：点中某一项后返回它的值。
Future<T?> showChoiceDialog<T>(
  BuildContext context, {
  required String title,
  required List<ChoiceOption<T>> options,
  required T selected,
}) {
  return showDialog<T>(
    context: context,
    builder: (ctx) {
      final scheme = Theme.of(ctx).colorScheme;
      return SimpleDialog(
        title: Text(title),
        contentPadding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          for (final option in options)
            ListTile(
              title: Text(option.label),
              subtitle: option.description == null
                  ? null
                  : Text(
                      option.description!,
                      style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                    ),
              trailing: option.value == selected
                  ? Icon(Icons.check_circle_rounded, color: scheme.primary)
                  : null,
              onTap: () => Navigator.of(ctx).pop(option.value),
            ),
        ],
      );
    },
  );
}