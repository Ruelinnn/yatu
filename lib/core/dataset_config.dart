/// 本地测试数据集路径解析（纯 Dart，可被命令行工具和测试共用）。
///
/// 优先级：命令行 `--dataset` > 环境变量 `YATU_DATASET_PATH` > 项目根目录的
/// `dataset_config.json`（已在 .gitignore 中忽略，不记录到仓库）。
/// 数据集只读，任何结果都写到独立输出目录，不写回数据集。
library;

import 'dart:convert';
import 'dart:io';

/// 数据集配置错误：消息可以直接展示给用户。
class DatasetConfigException implements Exception {
  const DatasetConfigException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 数据集根目录及其来源说明（用于提示，不包含敏感内容）。
class DatasetLocation {
  const DatasetLocation(this.path, this.source);

  final String path;

  /// '命令行参数' / '环境变量 YATU_DATASET_PATH' / 'dataset_config.json'
  final String source;
}

/// 从命令行参数中取出 `--dataset <路径>` 或 `--dataset=<路径>`。
String? datasetPathFromArgs(List<String> args) {
  for (var i = 0; i < args.length; i++) {
    final a = args[i];
    if (a == '--dataset' && i + 1 < args.length) return args[i + 1];
    if (a.startsWith('--dataset=')) return a.substring('--dataset='.length);
  }
  return null;
}

/// 读取 `dataset_config.json` 中的 `datasetPath`；文件不存在返回 null。
String? datasetPathFromConfigFile(String configPath) {
  final file = File(configPath);
  if (!file.existsSync()) return null;
  Object? decoded;
  try {
    decoded = jsonDecode(file.readAsStringSync());
  } catch (_) {
    throw DatasetConfigException('本地配置文件不是合法的 JSON：$configPath');
  }
  if (decoded is! Map || decoded['datasetPath'] is! String) {
    throw DatasetConfigException('本地配置文件缺少字符串字段 datasetPath：$configPath');
  }
  final path = (decoded['datasetPath'] as String).trim();
  if (path.isEmpty) {
    throw const DatasetConfigException('本地配置文件的 datasetPath 为空');
  }
  return path;
}

/// 解析数据集位置；三处都没有配置时返回 null（调用方给出引导提示，不算错误）。
DatasetLocation? resolveDatasetLocation({
  required List<String> args,
  required Map<String, String> environment,
  String? projectRoot,
}) {
  final fromArg = datasetPathFromArgs(args);
  if (fromArg != null && fromArg.trim().isNotEmpty) {
    return DatasetLocation(fromArg.trim(), '命令行参数');
  }
  final fromEnv = environment['YATU_DATASET_PATH'];
  if (fromEnv != null && fromEnv.trim().isNotEmpty) {
    return DatasetLocation(fromEnv.trim(), '环境变量 YATU_DATASET_PATH');
  }
  final root = projectRoot ?? Directory.current.path;
  final fromFile = datasetPathFromConfigFile('$root/dataset_config.json');
  if (fromFile != null) {
    return DatasetLocation(fromFile, 'dataset_config.json');
  }
  return null;
}

/// 校验数据集目录存在；不存在时抛出带操作提示的异常。
void ensureDatasetExists(DatasetLocation location) {
  if (!Directory(location.path).existsSync()) {
    throw DatasetConfigException(
      '找不到测试数据集目录（来源：${location.source}）。\n'
      '请检查路径是否正确，或在项目根目录创建 dataset_config.json：\n'
      '  {"datasetPath": "<你的数据集目录>"}\n'
      '该文件已被 .gitignore 忽略，不会提交到仓库。',
    );
  }
}