import 'dart:io' show Platform;
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'core/app_info.dart';
import 'core/app_log.dart';
import 'state/app_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppLog.init();
  AppLog.info(
    '应用',
    '启动压图',
    data: {
      'version': '$kAppVersion ($kAppBuildNumber)',
      'os': Platform.operatingSystem,
      'osVersion': Platform.operatingSystemVersion,
      'logFile': AppLog.logFilePath ?? '未初始化',
    },
  );

  // 界面构建/渲染异常：记录完整异常与堆栈，方便在「设置 → 运行日志」里溯源。
  final previousOnError = FlutterError.onError;
  FlutterError.onError = (details) {
    AppLog.error(
      '界面',
      '界面构建或渲染异常',
      error: details.exception,
      stackTrace: details.stack,
      data: {
        if (details.library != null) '库': details.library,
        if (details.context != null) '位置': details.context,
      },
    );
    if (previousOnError != null) {
      previousOnError(details);
    } else {
      FlutterError.presentError(details);
    }
  };

  // 未被捕获的异步异常：写入日志并标记为已处理，避免仅弹错而无记录。
  PlatformDispatcher.instance.onError = (error, stack) {
    AppLog.error('应用', '未捕获的异步异常', error: error, stackTrace: stack);
    return true;
  };

  final prefs = await SharedPreferences.getInstance();
  final controller = AppController(prefs)..loadSettings();
  runApp(ZipSqueezerApp(controller: controller));
}