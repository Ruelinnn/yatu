/// 应用主题：Material 3，支持系统动态取色（dynamic_color），无动态色时退回默认墨绿种子色。
library;

import 'package:dynamic_color/dynamic_color.dart';
import 'package:material_ui/material_ui.dart';

/// 默认种子色（取不到系统动态色时使用）。
const Color kFallbackSeed = Color(0xFF3E6B5A);

/// 中文无衬线回退字体：优先使用系统自带的无衬线黑体，避免 Windows 回退到宋体。
const List<String> kSansFallback = [
  'Microsoft YaHei',
  'PingFang SC',
  'Noto Sans CJK SC',
  'Noto Sans SC',
  'Source Han Sans SC',
  'sans-serif',
];

/// 布局断点：达到该宽度后启用桌面侧边栏。
const double kWideLayoutBreakpoint = 900;

/// 布局断点：达到该宽度后首页 / 设置页改为两栏排版。
const double kTwoColumnBreakpoint = 1100;

/// 圆角规格。全项目统一使用这几档，避免同一层级出现多种圆角。
abstract final class AppRadius {
  /// 标签、输入框内小元素、Chip。
  static const double sm = 10;

  /// 小按钮、小图标底、Segment。
  static const double md = 14;

  /// 列表卡片、信息条。
  static const double lg = 20;

  /// 弹窗、底部面板、首页大选择区。
  static const double xl = 28;
}

/// 间距规格。
abstract final class AppSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 16;
  static const double lg = 24;
  static const double xl = 32;
}

ThemeData buildAppTheme(ColorScheme scheme) {
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    fontFamilyFallback: kSansFallback,
    scaffoldBackgroundColor: scheme.surface,
    splashFactory: InkSparkle.splashFactory,
    visualDensity: VisualDensity.standard,
  );

  final textTheme = base.textTheme.copyWith(
    headlineMedium: base.textTheme.headlineMedium?.copyWith(
      fontWeight: FontWeight.w700,
      letterSpacing: -0.5,
    ),
    headlineSmall: base.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
    titleLarge: base.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
    titleMedium: base.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
    titleSmall: base.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
    bodyMedium: base.textTheme.bodyMedium?.copyWith(height: 1.45),
    bodySmall: base.textTheme.bodySmall?.copyWith(height: 1.4),
    labelLarge: base.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
  );

  final smShape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.sm));
  final mdShape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md));
  final lgShape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg));

  return base.copyWith(
    textTheme: textTheme,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: textTheme.titleLarge?.copyWith(color: scheme.onSurface),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: scheme.surfaceContainerLow,
      shape: lgShape,
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(54),
        shape: const StadiumBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 24),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        disabledBackgroundColor: scheme.onSurface.withValues(alpha: 0.12),
        disabledForegroundColor: scheme.onSurface.withValues(alpha: 0.38),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(50),
        shape: const StadiumBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 24),
        side: BorderSide(color: scheme.outlineVariant),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        disabledForegroundColor: scheme.onSurface.withValues(alpha: 0.38),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        shape: const StadiumBorder(),
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(shape: const CircleBorder()),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: scheme.surfaceContainer,
      surfaceTintColor: Colors.transparent,
      indicatorColor: scheme.secondaryContainer,
      elevation: 0,
      height: 72,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      labelTextStyle: WidgetStatePropertyAll(
        TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: scheme.onSurface),
      ),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: scheme.surfaceContainer,
      indicatorColor: scheme.secondaryContainer,
      selectedLabelTextStyle: TextStyle(
        fontWeight: FontWeight.w700,
        color: scheme.onSurface,
      ),
      unselectedLabelTextStyle: TextStyle(color: scheme.onSurfaceVariant),
    ),
    chipTheme: ChipThemeData(
      shape: smShape,
      side: BorderSide(color: scheme.outlineVariant),
      showCheckmark: false,
      // 不设置 labelStyle：Material 3 需要按选中状态自动配置文字颜色，
      // 在这里统一指定字重会覆盖该状态颜色。字重由各 Chip 的 label 样式单独控制。
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        visualDensity: VisualDensity.compact,
        textStyle: const WidgetStatePropertyAll(
          TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
        ),
        shape: WidgetStatePropertyAll(mdShape),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        borderSide: BorderSide(color: scheme.primary, width: 2),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.xl)),
      titleTextStyle: textTheme.titleLarge?.copyWith(color: scheme.onSurface),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: scheme.inverseSurface,
      contentTextStyle: TextStyle(color: scheme.onInverseSurface),
      shape: mdShape,
    ),
    listTileTheme: ListTileThemeData(
      shape: mdShape,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: scheme.primary,
      linearTrackColor: scheme.surfaceContainerHighest,
      circularTrackColor: scheme.surfaceContainerHighest,
      strokeCap: StrokeCap.round,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected) ? scheme.onPrimary : null,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected) ? scheme.primary : null,
      ),
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant.withValues(alpha: 0.6),
      thickness: 1,
      space: 1,
    ),
  );
}

/// 浅色主题；[dynamic] 为空时使用默认种子色。
ThemeData buildLightTheme(ColorScheme? dynamic) =>
    buildAppTheme(dynamic ?? ColorScheme.fromSeed(seedColor: kFallbackSeed));

/// 深色主题；[dynamic] 为空时使用默认种子色。
ThemeData buildDarkTheme(ColorScheme? dynamic) =>
    buildAppTheme(
      dynamic ??
          ColorScheme.fromSeed(
            seedColor: kFallbackSeed,
            brightness: Brightness.dark,
          ),
    );

/// 用 DynamicColorBuilder 包住整个 App，跟随系统壁纸取色。
class AppThemeBuilder extends StatelessWidget {
  const AppThemeBuilder({
    super.key,
    required this.useDynamicColor,
    required this.builder,
  });

  final bool useDynamicColor;
  final Widget Function(BuildContext context, ThemeData light, ThemeData dark)
      builder;

  @override
  Widget build(BuildContext context) {
    return DynamicColorBuilder(
      builder: (lightDynamic, darkDynamic) {
        final light = buildLightTheme(useDynamicColor ? lightDynamic : null);
        final dark = buildDarkTheme(useDynamicColor ? darkDynamic : null);
        return builder(context, light, dark);
      },
    );
  }
}