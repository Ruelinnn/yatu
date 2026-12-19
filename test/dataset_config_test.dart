import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zip_squeezer/core/dataset_config.dart';

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('yatu_dataset_cfg_');
  });

  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  test('三处都未配置时返回 null，不抛异常', () {
    final r = resolveDatasetLocation(
      args: const [],
      environment: const {},
      projectRoot: tmp.path,
    );
    expect(r, isNull);
  });

  test('命令行 --dataset 优先级最高', () {
    File('${tmp.path}/dataset_config.json').writeAsStringSync('{"datasetPath": "/cfg"}');
    final r = resolveDatasetLocation(
      args: const ['--dataset', '/cli'],
      environment: const {'YATU_DATASET_PATH': '/env'},
      projectRoot: tmp.path,
    );
    expect(r!.path, '/cli');
    expect(r.source, '命令行参数');
  });

  test('支持 --dataset=路径 写法', () {
    final r = resolveDatasetLocation(
      args: const ['--dataset=/cli/eq'],
      environment: const {},
      projectRoot: tmp.path,
    );
    expect(r!.path, '/cli/eq');
  });

  test('没有命令行参数时读取环境变量', () {
    File('${tmp.path}/dataset_config.json').writeAsStringSync('{"datasetPath": "/cfg"}');
    final r = resolveDatasetLocation(
      args: const [],
      environment: const {'YATU_DATASET_PATH': '/env'},
      projectRoot: tmp.path,
    );
    expect(r!.path, '/env');
    expect(r.source, contains('YATU_DATASET_PATH'));
  });

  test('最后读取项目根目录 dataset_config.json', () {
    File('${tmp.path}/dataset_config.json').writeAsStringSync('{"datasetPath": "D:/data/set"}');
    final r = resolveDatasetLocation(
      args: const [],
      environment: const {},
      projectRoot: tmp.path,
    );
    expect(r!.path, 'D:/data/set');
    expect(r.source, 'dataset_config.json');
  });

  test('配置文件不是合法 JSON 时给出明确错误', () {
    File('${tmp.path}/dataset_config.json').writeAsStringSync('{not json');
    expect(
      () => resolveDatasetLocation(args: const [], environment: const {}, projectRoot: tmp.path),
      throwsA(isA<DatasetConfigException>()),
    );
  });

  test('配置文件缺少 datasetPath 时给出明确错误', () {
    File('${tmp.path}/dataset_config.json').writeAsStringSync('{"path": "/x"}');
    expect(
      () => resolveDatasetLocation(args: const [], environment: const {}, projectRoot: tmp.path),
      throwsA(isA<DatasetConfigException>()),
    );
  });

  test('数据集目录不存在时提示清楚，而不是直接崩溃', () {
    final loc = DatasetLocation('${tmp.path}/missing', '命令行参数');
    expect(
      () => ensureDatasetExists(loc),
      throwsA(isA<DatasetConfigException>().having((e) => e.message, 'message', contains('找不到测试数据集目录'))),
    );
  });

  test('数据集目录存在时校验通过', () {
    final loc = DatasetLocation(tmp.path, '命令行参数');
    expect(() => ensureDatasetExists(loc), returnsNormally);
  });
}