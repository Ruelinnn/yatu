import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';

import 'state/app_controller.dart';
import 'theme/app_theme.dart';
import 'ui/main_shell.dart';
import 'ui/widgets/desktop.dart';

class ZipSqueezerApp extends StatelessWidget {
  const ZipSqueezerApp({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final desktop = isDesktopTargetPlatform(defaultTargetPlatform);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        return AppThemeBuilder(
          useDynamicColor: controller.dynamicColor,
          desktop: desktop,
          builder: (context, light, dark) {
            return MaterialApp(
              title: '压图',
              debugShowCheckedModeBanner: false,
              theme: light,
              darkTheme: dark,
              themeMode: controller.themeMode,
              // 电脑端不用鼠标拖拽滚动页面；滚轮、触控板和右侧滚动条正常使用。
              scrollBehavior: desktop ? const DesktopScrollBehavior() : null,
              home: MainShell(controller: controller),
            );
          },
        );
      },
    );
  }
}