import 'dart:ui' show PointerDeviceKind;

import 'package:material_ui/material_ui.dart';

/// 电脑端滚动行为：保留鼠标滚轮和触控板，但禁用“按住鼠标拖动页面滚动”，
/// 避免电脑上出现手机式拖拽滑动。图片查看器的缩放/平移由 InteractiveViewer 自己处理。
class DesktopScrollBehavior extends MaterialScrollBehavior {
  const DesktopScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const {
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
      };
}

/// 电脑端二级页面顶栏：返回按钮 + 标题 + 当前文件名 + 右侧操作按钮。
/// 替代手机式 AppBar（居左大返回箭头、底部叠一行文件名）。
class DesktopPageBar extends StatelessWidget {
  const DesktopPageBar({
    super.key,
    required this.title,
    this.subtitle,
    this.onBack,
    this.actions = const [],
  });

  final String title;
  final String? subtitle;
  final VoidCallback? onBack;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      height: 60,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(
          bottom: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.55)),
        ),
      ),
      child: Row(
        children: [
          if (onBack != null)
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: IconButton(
                tooltip: '返回',
                onPressed: onBack,
                icon: const Icon(Icons.arrow_back_rounded, size: 20),
              ),
            ),
          Text(title, style: theme.textTheme.titleMedium),
          if (subtitle != null && subtitle!.isNotEmpty) ...[
            const SizedBox(width: 14),
            Container(width: 1, height: 18, color: scheme.outlineVariant),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                subtitle!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ] else
            const Spacer(),
          if (actions.isNotEmpty) ...[
            const SizedBox(width: 12),
            Row(mainAxisSize: MainAxisSize.min, children: actions),
          ],
        ],
      ),
    );
  }
}