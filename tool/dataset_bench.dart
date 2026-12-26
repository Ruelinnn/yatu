// 本地私人数据集基准工具：只读取数据集，把压缩对比结果写到独立目录。
//
// 用法：
//   dart run tool/dataset_bench.dart --help
//   dart run tool/dataset_bench.dart --dataset <目录> --preset comic --limit 10
//
// 数据集路径优先级：--dataset > 环境变量 YATU_DATASET_PATH > 项目根目录 dataset_config.json。
// 不会修改、覆盖或上传数据集里的任何文件；输出里只记录相对路径，不记录本机绝对路径。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:image/image.dart' as img;
import 'package:zip_squeezer/core/dataset_config.dart';
import 'package:zip_squeezer/core/image_metrics.dart';
import 'package:zip_squeezer/core/models.dart';
import 'package:zip_squeezer/core/target_compressor.dart';

const _imageExts = {'jpg', 'jpeg', 'png', 'webp', 'bmp', 'gif', 'tif', 'tiff'};
const _zipExts = {'zip', 'cbz'};
const _unsupportedExts = {'7z', 'cb7', 'rar', 'cbr'};

class _Sample {
  _Sample({
    required this.source,
    required this.name,
    required this.bytes,
    required this.preset,
  });

  /// 相对数据集根目录的来源（压缩包为 “包名/内部路径”）。
  final String source;
  final String name;
  final Uint8List bytes;
  final ContentPreset preset;
}

class _Skipped {
  _Skipped(this.source, this.reason);
  final String source;
  final String reason;
}

String _ext(String path) {
  final dot = path.lastIndexOf('.');
  if (dot < 0 || dot == path.length - 1) return '';
  return path.substring(dot + 1).toLowerCase();
}

ContentPreset? _parsePreset(String? value) => switch (value) {
      'comic' => ContentPreset.comic,
      'photo' => ContentPreset.photo,
      'general' => ContentPreset.general,
      _ => null,
    };

/// 未指定 --preset 时按路径归类：comic/manga → 漫画，photo → 照片，其余通用。
ContentPreset _inferPreset(String relativePath) {
  final lower = relativePath.toLowerCase();
  if (lower.contains('comic') || lower.contains('manga')) return ContentPreset.comic;
  if (lower.contains('photo')) return ContentPreset.photo;
  return ContentPreset.general;
}

/// 从压缩包里均匀抽取最多 [maxPerArchive] 张图片，避免只测到开头几页。
List<ArchiveFile> _pickEntries(List<ArchiveFile> images, int maxPerArchive) {
  if (images.length <= maxPerArchive) return images;
  if (maxPerArchive <= 1) return [images.first];
  final picked = <ArchiveFile>[];
  for (var i = 0; i < maxPerArchive; i++) {
    final idx = (i * (images.length - 1) / (maxPerArchive - 1)).round();
    final f = images[idx];
    if (!picked.contains(f)) picked.add(f);
  }
  return picked;
}

List<_Sample> _scanDataset(
  Directory root, {
  required int maxPerArchive,
  required List<_Skipped> skipped,
}) {
  final samples = <_Sample>[];
  final entities = root.listSync(recursive: true, followLinks: false)
    ..sort((a, b) => a.path.compareTo(b.path));
  final prefix = root.path.endsWith(Platform.pathSeparator)
      ? root.path
      : '${root.path}${Platform.pathSeparator}';

  for (final entity in entities) {
    if (entity is! File) continue;
    final rel = entity.path.substring(prefix.length).replaceAll('\\', '/');
    final ext = _ext(rel);
    if (_imageExts.contains(ext)) {
      final bytes = entity.readAsBytesSync();
      final name = rel.split('/').last;
      samples.add(_Sample(
        source: rel,
        name: name,
        bytes: bytes,
        preset: _inferPreset(rel),
      ));
    } else if (_zipExts.contains(ext)) {
      _scanZip(entity, rel, maxPerArchive, skipped, samples);
    } else if (_unsupportedExts.contains(ext)) {
      skipped.add(_Skipped(rel, '纯 Dart 工具暂不解析 .$ext，请先手动解压到图片目录再测'));
    }
  }
  samples.sort((a, b) => a.source.compareTo(b.source));
  return samples;
}

void _scanZip(
  File file,
  String rel,
  int maxPerArchive,
  List<_Skipped> skipped,
  List<_Sample> samples,
) {
  InputFileStream? stream;
  final opened = <ArchiveFile>[];
  try {
    stream = InputFileStream(file.path);
    final archive = ZipDecoder().decodeStream(stream);
    final images = archive.files
        .where((f) => f.isFile && _imageExts.contains(_ext(f.name)) && !f.name.startsWith('__MACOSX/'))
        .toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    if (images.isEmpty) {
      skipped.add(_Skipped(rel, '压缩包内没有可识别的图片'));
      return;
    }
    for (final f in _pickEntries(images, maxPerArchive)) {
      final bytes = f.readBytes();
      opened.add(f);
      if (bytes == null || bytes.isEmpty) continue;
      final inner = f.name.replaceAll('\\', '/');
      samples.add(_Sample(
        source: '$rel/$inner',
        name: inner.split('/').last,
        bytes: bytes,
        preset: _inferPreset(rel),
      ));
    }
  } catch (e) {
    skipped.add(_Skipped(rel, '压缩包读取失败：$e'));
  } finally {
    for (final f in opened) {
      try {
        f.closeSync();
      } catch (_) {
        // 已读完的条目关闭失败不影响结果
      }
    }
    try {
      stream?.closeSync();
    } catch (_) {}
  }
}

void _printHelp() {
  stdout.writeln('''
Yatu 本地数据集基准工具（只读数据集，不修改原始素材）

用法：dart run tool/dataset_bench.dart [选项]

  --dataset <目录>        数据集根目录；不传时依次读取环境变量 YATU_DATASET_PATH、
                          项目根目录 dataset_config.json（{"datasetPath": "..."}）
  --preset <类型>         comic | photo | general；不传时按路径名推断
  --mode <模式>           auto（默认，按清晰度标准压缩）| target（压到指定大小）
  --format <格式>         auto（默认）| jpeg | png；target + png 时才会触发调色板减色对比
  --target-kb <KB>        mode=target 时每张图的目标大小（KB），默认 300
  --limit <张数>          最多测试多少张图片，默认 24；0 表示不限
  --max-per-archive <n>   每个压缩包最多均匀抽取多少张，默认 8
  --out <目录>            结果输出目录，默认 benchmark_results/run-<时间>
  --palette-compare       仅 mode=target：同图分别用 octree / neuralNet 做调色板减色并对比记录
  --list                  只列出将参与测试的条目，不做压缩
  --help                  显示本说明

输出：results.json 与 summary.md（只含相对路径、体积、耗时、PSNR/SSIM，不含图片内容）。
''');
}

class _Args {
  final Map<String, String> values = {};
  bool list = false;
  bool help = false;
  bool paletteCompare = false;
}

_Args _parseArgs(List<String> raw) {
  const valueFlags = {'--dataset', '--preset', '--mode', '--format', '--target-kb', '--limit', '--max-per-archive', '--out'};
  final out = _Args();
  for (var i = 0; i < raw.length; i++) {
    final a = raw[i];
    if (a == '--help' || a == '-h') {
      out.help = true;
    } else if (a == '--list') {
      out.list = true;
    } else if (a == '--palette-compare') {
      out.paletteCompare = true;
    } else if (valueFlags.contains(a)) {
      if (i + 1 >= raw.length) {
        throw DatasetConfigException('选项 $a 后面缺少取值');
      }
      out.values[a] = raw[++i];
    } else if (a.startsWith('--') && a.contains('=')) {
      final eq = a.indexOf('=');
      final key = a.substring(0, eq);
      if (!valueFlags.contains(key)) throw DatasetConfigException('未知选项：$key');
      out.values[key] = a.substring(eq + 1);
    } else {
      throw DatasetConfigException('未知参数：$a（用 --help 查看用法）');
    }
  }
  return out;
}

int _intArg(Map<String, String> values, String key, int fallback) {
  final v = values[key];
  if (v == null) return fallback;
  final n = int.tryParse(v);
  if (n == null || n < 0) throw DatasetConfigException('$key 需要非负整数，收到：$v');
  return n;
}

String _kb(int bytes) => (bytes / 1024).toStringAsFixed(1);
String _pct(double ratio) => '${(ratio * 100).toStringAsFixed(1)}%';

/// 计算压缩结果相对原图的 PSNR/SSIM；原图已按 EXIF 方向旋正，结果图也先旋正。
({double psnr, double ssim}) _qualityOf(img.Image? before, CompressedImage result) {
  if (before == null) return (psnr: 99.0, ssim: 1.0);
  final rawAfter = result.passthrough ? before : img.decodeImage(result.bytes);
  if (rawAfter == null) return (psnr: 99.0, ssim: 1.0);
  final after = result.passthrough ? rawAfter : img.bakeOrientation(rawAfter);
  final m = compareImages(before, after);
  return (psnr: m.psnr, ssim: m.ssim);
}

void main(List<String> argv) async {
  try {
    final args = _parseArgs(argv);
    if (args.help) {
      _printHelp();
      return;
    }
    final location = resolveDatasetLocation(
      args: argv,
      environment: Platform.environment,
    );
    if (location == null) {
      stdout.writeln('未配置测试数据集，本次不执行测试。\n'
          '任选一种方式配置（数据集放在项目仓库之外）：\n'
          '  1. --dataset <目录>\n'
          '  2. 环境变量 YATU_DATASET_PATH=<目录>\n'
          '  3. 项目根目录创建 dataset_config.json：{"datasetPath": "<目录>"}\n'
          '详见 docs/DATASET.md。');
      return;
    }
    ensureDatasetExists(location);
    final root = Directory(location.path).absolute;

    final presetArg = args.values['--preset'];
    if (presetArg != null && _parsePreset(presetArg) == null) {
      throw DatasetConfigException('--preset 只能是 comic / photo / general');
    }
    final modeArg = args.values['--mode'] ?? 'auto';
    if (modeArg != 'auto' && modeArg != 'target') {
      throw DatasetConfigException('--mode 只能是 auto 或 target');
    }
    if (args.paletteCompare && modeArg != 'target') {
      throw const DatasetConfigException('--palette-compare 仅支持配合 --mode target 使用');
    }
    final formatArg = args.values['--format'] ?? 'auto';
    final outFormat = switch (formatArg) {
      'auto' => OutputFormat.auto,
      'jpeg' => OutputFormat.jpeg,
      'png' => OutputFormat.png,
      _ => throw const DatasetConfigException('--format 只能是 auto / jpeg / png'),
    };
    final targetKb = _intArg(args.values, '--target-kb', 300);
    if (modeArg == 'target' && (targetKb <= 0 || targetKb > 100000)) {
      throw DatasetConfigException('--target-kb 需在 1–100000 之间');
    }
    final limit = _intArg(args.values, '--limit', 24);
    final maxPerArchive = _intArg(args.values, '--max-per-archive', 8);
    if (maxPerArchive < 1) throw const DatasetConfigException('--max-per-archive 至少为 1');

    final skipped = <_Skipped>[];
    var samples = _scanDataset(root, maxPerArchive: maxPerArchive, skipped: skipped);
    if (limit > 0 && samples.length > limit) samples = samples.sublist(0, limit);
    stdout.writeln('数据集来源：${location.source}，共选中 ${samples.length} 张图片');
    for (final s in skipped) {
      stdout.writeln('  跳过：${s.source}（${s.reason}）');
    }
    if (samples.isEmpty) {
      stdout.writeln('没有可测试的图片。请确认数据集目录结构见 docs/DATASET.md。');
      return;
    }
    if (args.list) {
      for (var i = 0; i < samples.length; i++) {
        stdout.writeln('${(i + 1).toString().padLeft(3)}. ${samples[i].source}  ${_kb(samples[i].bytes.length)}KB');
      }
      return;
    }

    final stamp = DateTime.now().toUtc().toIso8601String().replaceAll(RegExp(r'[:.]'), '-');
    final outPath = args.values['--out'] ?? 'benchmark_results/run-$stamp';
    final outDir = Directory(outPath).absolute;
    String withTrailingSlash(String p) => p.endsWith('/') ? p : '$p/';
    final outCanonical = withTrailingSlash(outDir.uri.normalizePath().path);
    final dataCanonical = withTrailingSlash(root.uri.normalizePath().path);
    if (outCanonical.startsWith(dataCanonical)) {
      throw const DatasetConfigException('输出目录不能放在数据集目录内，请换一个位置');
    }
    outDir.createSync(recursive: true);

    final items = <Map<String, Object?>>[];
    for (var i = 0; i < samples.length; i++) {
      final s = samples[i];
      final preset = _parsePreset(presetArg) ?? s.preset;
      final options = modeArg == 'auto'
          ? CompressionOptions(targetBytes: 1, autoTarget: true, preset: preset, format: outFormat)
          : CompressionOptions(targetBytes: targetKb * 1024, preset: preset, format: outFormat);
      final label = '${i + 1}/${samples.length} ${s.source}';
      stdout.write('[$label] ... ');
      final sw = Stopwatch()..start();
      try {
        final result = TargetCompressor.compressToTarget(s.bytes, name: s.name, options: options);
        sw.stop();
        final rawBefore = img.decodeImage(s.bytes);
        final before = rawBefore == null ? null : img.bakeOrientation(rawBefore);
        final mainQuality = _qualityOf(before, result);
        final psnr = mainQuality.psnr;
        final ssim = mainQuality.ssim;
        final item = <String, Object?>{
          'index': i + 1,
          'source': s.source,
          'preset': preset.name,
          'inputBytes': s.bytes.length,
          'outputBytes': result.bytes.length,
          'ratio': 1 - result.bytes.length / s.bytes.length,
          'outputFormat': result.format,
          'width': result.width,
          'height': result.height,
          'quality': result.quality,
          'passthrough': result.passthrough,
          'elapsedMs': sw.elapsedMilliseconds,
          'psnr': double.parse(psnr.toStringAsFixed(2)),
          'ssim': double.parse(ssim.toStringAsFixed(4)),
        };
        if (args.paletteCompare) {
          final altSw = Stopwatch()..start();
          final alt = TargetCompressor.compressToTarget(
            s.bytes,
            name: s.name,
            options: options,
            paletteQuantizer: img.QuantizeMethod.neuralNet,
          );
          altSw.stop();
          final altQuality = _qualityOf(before, alt);
          item['paletteCompare'] = {
            'octree': {
              'outputBytes': result.bytes.length,
              'outputFormat': result.format,
              'psnr': double.parse(psnr.toStringAsFixed(2)),
              'ssim': double.parse(ssim.toStringAsFixed(4)),
              'elapsedMs': sw.elapsedMilliseconds,
            },
            'neuralNet': {
              'outputBytes': alt.bytes.length,
              'outputFormat': alt.format,
              'psnr': double.parse(altQuality.psnr.toStringAsFixed(2)),
              'ssim': double.parse(altQuality.ssim.toStringAsFixed(4)),
              'elapsedMs': altSw.elapsedMilliseconds,
            },
          };
        }
        items.add(item);
        stdout.writeln('${_kb(s.bytes.length)}KB → ${_kb(result.bytes.length)}KB，'
            'PSNR ${psnr.toStringAsFixed(2)}，SSIM ${ssim.toStringAsFixed(4)}，${sw.elapsedMilliseconds}ms');
      } catch (e) {
        sw.stop();
        items.add({
          'index': i + 1,
          'source': s.source,
          'preset': preset.name,
          'inputBytes': s.bytes.length,
          'error': e.toString(),
        });
        stdout.writeln('失败：$e');
      }
    }

    final ok = items.where((e) => e['error'] == null).toList();
    final inTotal = ok.fold<int>(0, (a, e) => a + (e['inputBytes'] as int));
    final outTotal = ok.fold<int>(0, (a, e) => a + (e['outputBytes'] as int));
    final avgMs = ok.isEmpty ? 0.0 : ok.fold<double>(0, (a, e) => a + (e['elapsedMs'] as int)) / ok.length;
    final avgPsnr = ok.isEmpty ? 0.0 : ok.fold<double>(0, (a, e) => a + (e['psnr'] as double)) / ok.length;
    final avgSsim = ok.isEmpty ? 0.0 : ok.fold<double>(0, (a, e) => a + (e['ssim'] as double)) / ok.length;
    Map<String, Object?> groupStats(ContentPreset p) {
      final g = ok.where((e) => e['preset'] == p.name).toList();
      final gi = g.fold<int>(0, (a, e) => a + (e['inputBytes'] as int));
      final go = g.fold<int>(0, (a, e) => a + (e['outputBytes'] as int));
      return {
        'count': g.length,
        'inputBytes': gi,
        'outputBytes': go,
        'savedRatio': gi == 0 ? 0.0 : 1 - go / gi,
      };
    }

    final report = {
      'generatedAt': DateTime.now().toUtc().toIso8601String(),
      'platform': Platform.operatingSystem,
      'parameters': {
        'mode': modeArg,
        'format': formatArg,
        'targetKb': modeArg == 'target' ? targetKb : null,
        'preset': presetArg ?? 'byPath',
        'selected': samples.length,
        'maxPerArchive': maxPerArchive,
        'paletteCompare': args.paletteCompare,
      },
      'summary': {
        'succeeded': ok.length,
        'failed': items.length - ok.length,
        'inputBytes': inTotal,
        'outputBytes': outTotal,
        'savedRatio': inTotal == 0 ? 0.0 : 1 - outTotal / inTotal,
        'avgElapsedMs': double.parse(avgMs.toStringAsFixed(1)),
        'avgPsnr': double.parse(avgPsnr.toStringAsFixed(2)),
        'avgSsim': double.parse(avgSsim.toStringAsFixed(4)),
        'byPreset': {
          for (final p in ContentPreset.values) p.name: groupStats(p),
        },
      },
      'skipped': [for (final s in skipped) {'source': s.source, 'reason': s.reason}],
      'items': items,
    };
    File('${outDir.path}/results.json').writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert(report),
    );

    final md = StringBuffer()
      ..writeln('# 数据集基准结果')
      ..writeln()
      ..writeln('- 时间（UTC）：${report['generatedAt']}')
      ..writeln('- 平台：${report['platform']}')
      ..writeln('- 参数：模式 $modeArg${modeArg == 'target' ? '，目标 $targetKb KB' : ''}，格式 $formatArg，预设 ${presetArg ?? '按路径推断'}')
      ..writeln('- 成功 ${ok.length} 张，失败 ${items.length - ok.length} 张；'
          '总体积 ${_kb(inTotal)}KB → ${_kb(outTotal)}KB（节省 ${_pct(inTotal == 0 ? 0 : 1 - outTotal / inTotal)}）')
      ..writeln('- 平均耗时 ${avgMs.toStringAsFixed(1)}ms，平均 PSNR ${avgPsnr.toStringAsFixed(2)}dB，平均 SSIM ${avgSsim.toStringAsFixed(4)}')
      ..writeln()
      ..writeln('| # | 来源 | 预设 | 原 KB | 压缩后 KB | 压缩率 | 尺寸 | 输出 | PSNR | SSIM | 耗时 ms |')
      ..writeln('|---:|---|---|---:|---:|---:|---|---|---:|---:|---:|');
    for (final e in items) {
      if (e['error'] != null) {
        md.writeln('| ${e['index']} | ${e['source']} | ${e['preset']} | ${_kb(e['inputBytes'] as int)} | - | - | - | 失败 | - | - | - |');
        continue;
      }
      md.writeln('| ${e['index']} | ${e['source']} | ${e['preset']} | ${_kb(e['inputBytes'] as int)} | '
          '${_kb(e['outputBytes'] as int)} | ${_pct(e['ratio'] as double)} | ${e['width']}×${e['height']} | '
          '${e['outputFormat']}${e['passthrough'] == true ? '（直通）' : ''} | ${e['psnr']} | ${e['ssim']} | ${e['elapsedMs']} |');
    }
    final compared = ok.where((e) => e['paletteCompare'] != null).toList();
    if (compared.isNotEmpty) {
      md
        ..writeln()
        ..writeln('## Octree vs neuralNet 调色板对比')
        ..writeln()
        ..writeln('| # | 来源 | octree KB | octree PSNR | octree SSIM | neuralNet KB | neuralNet PSNR | neuralNet SSIM |')
        ..writeln('|---:|---|---:|---:|---:|---:|---:|---:|');
      for (final e in compared) {
        final c = e['paletteCompare'] as Map;
        final o = c['octree'] as Map;
        final n = c['neuralNet'] as Map;
        md.writeln('| ${e['index']} | ${e['source']} | ${_kb(o['outputBytes'] as int)} | ${o['psnr']} | '
            '${o['ssim']} | ${_kb(n['outputBytes'] as int)} | ${n['psnr']} | ${n['ssim']} |');
      }
    }
    if (skipped.isNotEmpty) {
      md
        ..writeln()
        ..writeln('## 跳过')
        ..writeln();
      for (final s in skipped) {
        md.writeln('- ${s.source}：${s.reason}');
      }
    }
    File('${outDir.path}/summary.md').writeAsStringSync(md.toString());
    stdout.writeln('完成：${outDir.path}/summary.md');
  } on DatasetConfigException catch (e) {
    stderr.writeln('提示：$e');
    exitCode = 2;
  }
}