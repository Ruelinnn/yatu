import 'package:material_ui/material_ui.dart';

import '../core/app_info.dart';
import '../core/app_log.dart';
import '../core/formats.dart';
import '../core/models.dart';
import '../state/app_controller.dart';
import '../theme/app_theme.dart';
import 'log_screen.dart';
import 'widgets/choice_dialog.dart';
import 'widgets/common.dart';
import 'widgets/target_dialog.dart';

/// 设置页：外观、默认压缩选项、输出设置、高级选项与关于。
///
/// 宽屏（电脑 / 平板横屏）下改为两栏：左栏放外观、输出与关于，右栏放压缩选项与使用提示。
class SettingsTab extends StatelessWidget {
  const SettingsTab({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final theme = Theme.of(context);
          final wide = MediaQuery.sizeOf(context).width >= kTwoColumnBreakpoint;

          final appearance = _section(
            label: '外观设置',
            card: _appearanceCard(context, theme),
          );
          final compressOptions = _section(
            label: '默认压缩选项',
            caption: '与首页同步，修改后会记住',
            card: _compressOptionsCard(context, theme),
          );
          final outputSettings = _section(
            label: '输出设置',
            card: _outputCard(context, theme),
          );
          final logs = _section(
            label: '运行日志',
            caption: '出错时用来追溯时间、操作、路径和堆栈，只保存在本机',
            card: _logsCard(context, theme),
          );
          final advanced = _section(
            label: '高级选项',
            caption: '一般保持默认即可',
            card: _advancedCard(context, theme),
          );
          final about = _section(
            label: '关于软件',
            card: _aboutCard(context, theme),
          );

          if (wide) {
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(40, 36, 40, 48),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1040),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('设置', style: theme.textTheme.headlineMedium),
                      const SizedBox(height: 24),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                appearance,
                                const SizedBox(height: 28),
                                outputSettings,
                                const SizedBox(height: 28),
                                logs,
                                const SizedBox(height: 28),
                                about,
                              ],
                            ),
                          ),
                          const SizedBox(width: 28),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                compressOptions,
                                const SizedBox(height: 28),
                                advanced,
                                const SizedBox(height: 28),
                                const _TipCard(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          }

          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 36),
            children: [
              Text('设置', style: theme.textTheme.headlineMedium),
              const SizedBox(height: 20),
              appearance,
              const SizedBox(height: 24),
              compressOptions,
              const SizedBox(height: 24),
              outputSettings,
              const SizedBox(height: 24),
              logs,
              const SizedBox(height: 24),
              advanced,
              const SizedBox(height: 24),
              about,
            ],
          );
        },
      ),
    );
  }

  Widget _section({
    required String label,
    String? caption,
    required Widget card,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(label),
        if (caption != null)
          Padding(
            padding: const EdgeInsets.only(left: 4, top: 2),
            child: Builder(
              builder: (context) => Text(
                caption,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
              ),
            ),
          ),
        const SizedBox(height: 10),
        card,
      ],
    );
  }

  Widget _appearanceCard(BuildContext context, ThemeData theme) {
    final scheme = theme.colorScheme;
    return Card(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.brightness_6_outlined, color: scheme.onSurfaceVariant),
                    const SizedBox(width: 10),
                    Text('主题模式', style: theme.textTheme.titleMedium),
                  ],
                ),
                const SizedBox(height: 12),
                SegmentedButton<ThemeMode>(
                  showSelectedIcon: false,
                  expandedInsets: EdgeInsets.zero,
                  segments: const [
                    ButtonSegment(
                      value: ThemeMode.system,
                      icon: Icon(Icons.settings_brightness_outlined, size: 18),
                      label: Text('跟随系统'),
                    ),
                    ButtonSegment(
                      value: ThemeMode.light,
                      icon: Icon(Icons.light_mode_outlined, size: 18),
                      label: Text('浅色'),
                    ),
                    ButtonSegment(
                      value: ThemeMode.dark,
                      icon: Icon(Icons.dark_mode_outlined, size: 18),
                      label: Text('深色'),
                    ),
                  ],
                  selected: {controller.themeMode},
                  onSelectionChanged: (s) => controller.setThemeMode(s.first),
                ),
              ],
            ),
          ),
          const Divider(indent: 16, endIndent: 16),
          SwitchListTile(
            secondary: Icon(Icons.palette_outlined, color: scheme.onSurfaceVariant),
            title: Text('动态取色（Material You）', style: theme.textTheme.titleMedium),
            subtitle: const Text('跟随系统壁纸取色，Android 12 及以上生效；关闭后使用默认墨绿配色'),
            value: controller.dynamicColor,
            onChanged: controller.setDynamicColor,
          ),
          const SizedBox(height: 6),
        ],
      ),
    );
  }

  Widget _compressOptionsCard(BuildContext context, ThemeData theme) {
    return Card(
      child: Column(
        children: [
          _SettingTile(
            icon: Icons.image_outlined,
            title: '内容类型',
            subtitle: contentPresetHint(controller.contentPreset),
            value: contentPresetLabel(controller.contentPreset),
            onTap: () async {
              final value = await showChoiceDialog<ContentPreset>(
                context,
                title: '内容类型',
                selected: controller.contentPreset,
                options: [
                  for (final preset in ContentPreset.values)
                    ChoiceOption(preset, contentPresetLabel(preset),
                        description: contentPresetHint(preset)),
                ],
              );
              if (value != null) controller.setContentPreset(value);
            },
          ),
          const Divider(indent: 16, endIndent: 16),
          SwitchListTile(
            secondary: Icon(Icons.privacy_tip_outlined, color: theme.colorScheme.onSurfaceVariant),
            title: Text('保留 EXIF 信息', style: theme.textTheme.titleMedium),
            subtitle: const Text('默认关闭；关闭时清除 EXIF 与 ICC。开启后仅保留下方勾选的内容，方向标签重置为 1，缩略图始终移除'),
            value: controller.keepExif,
            onChanged: controller.setKeepExif,
          ),
          if (controller.keepExif) ...[
            SwitchListTile(
              contentPadding: const EdgeInsets.only(left: 32, right: 16),
              title: const Text('保留拍摄时间'),
              subtitle: const Text('DateTime、DateTimeOriginal 等时间标签'),
              value: controller.keepExifTime,
              onChanged: controller.setKeepExifTime,
            ),
            SwitchListTile(
              contentPadding: const EdgeInsets.only(left: 32, right: 16),
              title: const Text('保留相机参数'),
              subtitle: const Text('厂商/机型、曝光、光圈、ISO、焦距与镜头型号'),
              value: controller.keepExifCamera,
              onChanged: controller.setKeepExifCamera,
            ),
            SwitchListTile(
              contentPadding: const EdgeInsets.only(left: 32, right: 16),
              title: const Text('保留 GPS 定位'),
              subtitle: const Text('包含拍摄地点经纬度，分享前请自行确认'),
              value: controller.keepExifGps,
              onChanged: controller.setKeepExifGps,
            ),
            SwitchListTile(
              contentPadding: const EdgeInsets.only(left: 32, right: 16),
              title: const Text('保留其他扩展信息'),
              subtitle: const Text('含厂商私有 MakerNote、设备/镜头序列号、用户注释等，隐私风险较高'),
              value: controller.keepExifOther,
              onChanged: controller.setKeepExifOther,
            ),
            _SettingTile(
              icon: Icons.event_outlined,
              title: '按拍摄年份筛选',
              subtitle: '仅当拍摄年份匹配时保留 EXIF；没有拍摄时间的图片不保留',
              value: controller.keepExifYear == null
                  ? '不限年份'
                  : '${controller.keepExifYear} 年',
              onTap: () async {
                final nowYear = DateTime.now().year;
                final value = await showChoiceDialog<int>(
                  context,
                  title: '按拍摄年份筛选 EXIF',
                  selected: controller.keepExifYear ?? 0,
                  options: [
                    const ChoiceOption(0, '不限年份',
                        description: '所有年份都按上方勾选的项目保留 EXIF'),
                    for (var y = nowYear; y >= nowYear - 15; y--)
                      ChoiceOption(y, '$y 年',
                          description: '仅保留拍摄年份为 $y 年的图片 EXIF，其余图片清除 EXIF'),
                  ],
                );
                if (value != null) {
                  controller.setKeepExifYear(value == 0 ? null : value);
                }
              },
            ),
          ],
          const Divider(indent: 16, endIndent: 16),
          _SettingTile(
            icon: Icons.flag_outlined,
            title: '目标大小',
            subtitle: '决定输出图片的清晰度与体积',
            value: controller.readerOptimize
                ? '阅读优化'
                : controller.autoTarget
                    ? '自动（推荐）'
                    : formatTargetLabel(controller.targetBytes),
            onTap: () => showTargetChoiceDialog(context, controller),
          ),
          const Divider(indent: 16, endIndent: 16),
          _SettingTile(
            icon: Icons.layers_outlined,
            title: '生效范围',
            subtitle: '目标大小作用于每张图，还是整个压缩包',
            value: controller.sizeMode == SizeMode.perImage ? '每张图片' : '整个压缩包',
            onTap: () async {
              final value = await showChoiceDialog<SizeMode>(
                context,
                title: '生效范围',
                selected: controller.sizeMode,
                options: const [
                  ChoiceOption(SizeMode.perImage, '每张图片',
                      description: '每一张图片都压到不超过目标大小'),
                  ChoiceOption(SizeMode.totalArchive, '整个压缩包',
                      description: '所有图片平分预算，让整个压缩包不超过目标大小'),
                ],
              );
              if (value != null) controller.setSizeMode(value);
            },
          ),
          const Divider(indent: 16, endIndent: 16),
          _SettingTile(
            icon: Icons.image_outlined,
            title: '输出格式',
            subtitle: '自动：不透明图转 JPEG，带透明的保留 PNG',
            value: switch (controller.format) {
              OutputFormat.auto => '自动',
              OutputFormat.jpeg => 'JPEG',
              OutputFormat.png => 'PNG',
            },
            onTap: () async {
              final value = await showChoiceDialog<OutputFormat>(
                context,
                title: '输出格式',
                selected: controller.format,
                options: const [
                  ChoiceOption(OutputFormat.auto, '自动',
                      description: '不透明图片转 JPEG；带透明像素的保留 PNG'),
                  ChoiceOption(OutputFormat.jpeg, 'JPEG',
                      description: '一律转 JPEG，透明区域铺白底'),
                  ChoiceOption(OutputFormat.png, 'PNG',
                      description: '无损保留 PNG，只能靠缩小尺寸达标'),
                ],
              );
              if (value != null) controller.setFormat(value);
            },
          ),
        ],
      ),
    );
  }

  Widget _outputCard(BuildContext context, ThemeData theme) {
    final scheme = theme.colorScheme;
    return Card(
      child: Column(
        children: [
          SwitchListTile(
            secondary: Icon(Icons.create_new_folder_outlined, color: scheme.onSurfaceVariant),
            title: Text('输出到原文件夹', style: theme.textTheme.titleMedium),
            subtitle: const Text('关闭时统一保存到「下载/压图」；安卓上原包位于「下载」及其子文件夹时才写回同一位置'),
            value: controller.outputSameFolder,
            onChanged: controller.setOutputSameFolder,
          ),
          const Divider(indent: 16, endIndent: 16),
          _SettingTile(
            icon: Icons.folder_zip_outlined,
            title: '压缩包格式',
            subtitle: '决定压缩结果的文件后缀',
            value: switch (controller.outputArchive) {
              OutputArchive.follow => '跟原名',
              OutputArchive.zip => 'zip',
              OutputArchive.cbz => 'cbz',
            },
            onTap: () async {
              final value = await showChoiceDialog<OutputArchive>(
                context,
                title: '压缩包格式',
                selected: controller.outputArchive,
                options: const [
                  ChoiceOption(OutputArchive.follow, '跟原名',
                      description: 'zip 压出 zip、cbz 压出 cbz；7z / cb7 转为 zip'),
                  ChoiceOption(OutputArchive.zip, 'zip', description: '压完一律是 .zip'),
                  ChoiceOption(OutputArchive.cbz, 'cbz',
                      description: '压完一律是 .cbz，漫画软件更容易认'),
                ],
              );
              if (value != null) controller.setOutputArchive(value);
            },
          ),
          const Divider(indent: 16, endIndent: 16),
          _SettingTile(
            icon: Icons.filter_alt_outlined,
            title: '小于指定大小不压缩',
            subtitle: '按整包大小判断：小于门槛的跳过不压，不生成新文件也不删原包',
            value: controller.minSkipBytes == 0
                ? '关闭'
                : '小于 ${formatBytes(controller.minSkipBytes)}',
            onTap: () => showMinSkipDialog(context, controller),
          ),
        ],
      ),
    );
  }

  Widget _advancedCard(BuildContext context, ThemeData theme) {
    return Card(
      child: _SettingTile(
        icon: Icons.aspect_ratio_rounded,
        title: '最大长边',
        subtitle: '自动：自动 / 阅读优化下为 1600，指定大小时不限尺寸',
        value: controller.maxLongEdge?.toString() ?? '自动',
        onTap: () async {
          final current = controller.maxLongEdge ?? 0;
          final value = await showChoiceDialog<int>(
            context,
            title: '最大长边',
            selected: current,
            options: const [
              ChoiceOption(0, '自动（推荐）',
                  description: '自动模式 / 阅读优化：长边压到 1600（漫画高清原页 2560）；指定大小：不限尺寸只降画质'),
              ChoiceOption(4096, '4096', description: '长边超过 4096 才缩小'),
              ChoiceOption(2560, '2560', description: '长边超过 2560 才缩小'),
              ChoiceOption(1920, '1920', description: '长边超过 1920 才缩小'),
            ],
          );
          if (value != null) {
            controller.setMaxLongEdge(value == 0 ? null : value);
          }
        },
      ),
    );
  }

  Widget _logsCard(BuildContext context, ThemeData theme) {
    final scheme = theme.colorScheme;
    return Card(
      child: Column(
        children: [
          ListTile(
            leading: Icon(Icons.receipt_long_outlined, color: scheme.onSurfaceVariant),
            title: Text('查看运行日志', style: theme.textTheme.titleMedium),
            subtitle: const Text('记录启动、选择文件、预览、压缩和异常的时间、输入/输出路径、错误信息与堆栈'),
            trailing: Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const LogScreen()),
            ),
          ),
          const Divider(indent: 16, endIndent: 16),
          ListTile(
            leading: Icon(Icons.folder_outlined, color: scheme.onSurfaceVariant),
            title: Text('日志保存位置', style: theme.textTheme.titleMedium),
            subtitle: Text(AppLog.logFilePath ?? '尚未初始化（仅保留本次运行的内存记录）'),
            onTap: () async {
              final ok = await AppLog.openLogFolder();
              if (!ok && context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('当前平台打不开日志文件夹，可在「查看运行日志」里复制全部内容'),
                  ),
                );
              }
            },
          ),
        ],
      ),
    );
  }

  Widget _aboutCard(BuildContext context, ThemeData theme) {
    final scheme = theme.colorScheme;
    return Card(
      child: Column(
        children: [
          ListTile(
            leading: const Icon(Icons.info_outline_rounded),
            title: const Text('关于压图'),
            subtitle: Text('版本 $kAppVersion（$kAppBuildNumber）'),
            onTap: () => showAboutDialog(
              context: context,
              applicationName: '压图',
              applicationVersion: '$kAppVersion ($kAppBuildNumber)',
              applicationIcon: Padding(
                padding: const EdgeInsets.all(8),
                child: Icon(Icons.compress_rounded, size: 40, color: scheme.primary),
              ),
              children: const [
                Text('把 zip / cbz / 7z 压缩包里的图片压到指定大小，重新打包成新的压缩包。'
                    '手机和电脑共用一套 Flutter 代码，所有处理都在本机完成。'),
              ],
            ),
          ),
          const Divider(indent: 16, endIndent: 16),
          const ListTile(
            leading: Icon(Icons.folder_zip_outlined),
            title: Text('支持的格式'),
            subtitle: Text(
              '输入：.zip / .cbz / .7z / .cb7\n'
              '输出：默认在原文件名后加 _compressed（可统一成 zip / cbz）',
            ),
            isThreeLine: true,
          ),
          const Divider(indent: 16, endIndent: 16),
          const ListTile(
            leading: Icon(Icons.lock_outline_rounded),
            title: Text('隐私与处理方式'),
            subtitle: Text(
              '不联网、不上传文件；压缩在后台线程完成，输出可用「保存 / 分享」另存',
            ),
            isThreeLine: true,
          ),
        ],
      ),
    );
  }
}

/// 桌面端右栏的使用提示（手机端不显示）。
class _TipCard extends StatelessWidget {
  const _TipCard();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
      decoration: BoxDecoration(
        color: scheme.primaryContainer.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.lightbulb_outline_rounded, size: 20, color: scheme.primary),
              const SizedBox(width: 8),
              Text('怎么选', style: theme.textTheme.titleMedium),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            '• 不确定选什么：压缩目标用「自动」，长边用「自动」。\n'
            '• 想尽量小：选 5 MB / 3 MB / 1 MB 等固定档位，范围设成「整个压缩包」。\n'
            '• 旧漫画包打开慢、翻页卡：用「阅读优化」，统一成基线 JPEG，不追求更小。\n'
            '• 开始前可在首页点「预览」，先看压缩后的效果。',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurface,
              height: 1.55,
            ),
          ),
        ],
      ),
    );
  }
}

class _SettingTile extends StatelessWidget {
  const _SettingTile({
    required this.icon,
    required this.title,
    required this.value,
    required this.onTap,
    this.subtitle,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ListTile(
      leading: Icon(icon, color: scheme.onSurfaceVariant),
      title: Text(title),
      subtitle: subtitle == null
          ? null
          : Text(
              subtitle!,
              style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 150),
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
        ],
      ),
      onTap: onTap,
    );
  }
}