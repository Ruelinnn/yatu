import 'package:material_ui/material_ui.dart';

import '../../core/models.dart';

/// 小节标题。
class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.titleMedium?.copyWith(
                color: theme.colorScheme.onSurface,
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// 小圆角标签（显示 -72% / 已达标 等）。
class InfoPill extends StatelessWidget {
  const InfoPill(
    this.text, {
    super.key,
    this.background,
    this.foreground,
  });

  final String text;
  final Color? background;
  final Color? foreground;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: background ?? scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: foreground ?? scheme.onSurfaceVariant,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}
/// 内容预设的显示名称。
String contentPresetLabel(ContentPreset preset) => switch (preset) {
      ContentPreset.general => '通用',
      ContentPreset.photo => '普通照片',
      ContentPreset.comic => '普通漫画',
    };

/// 内容预设的简短说明。
String contentPresetHint(ContentPreset preset) => switch (preset) {
      ContentPreset.general => '均衡体积与清晰度；压缩包里是漫画时会自动识别并按漫画浏览优化',
      ContentPreset.photo => '照片集保留高分辨率；同一批里的漫画会自动识别并按漫画浏览优化',
      ContentPreset.comic => '统一基线 JPEG 4:2:0、长边一般 1600（高清原页 2560），翻页更流畅，适合漫画与扫描件',
    };
