import 'package:material_ui/material_ui.dart';

import 'state/app_controller.dart';
import 'theme/app_theme.dart';
import 'ui/main_shell.dart';

class ZipSqueezerApp extends StatelessWidget {
  const ZipSqueezerApp({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        return AppThemeBuilder(
          useDynamicColor: controller.dynamicColor,
          builder: (context, light, dark) {
            return MaterialApp(
              title: '压图',
              debugShowCheckedModeBanner: false,
              theme: light,
              darkTheme: dark,
              themeMode: controller.themeMode,
              home: MainShell(controller: controller),
            );
          },
        );
      },
    );
  }
}