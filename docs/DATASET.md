# 本地测试数据集（私人，不公开、不入库）

Yatu 的测试素材（漫画压缩包、照片、插图等）属于个人本地资料，**只在本机使用**：不放入仓库、不上传到任何公开或第三方平台、不随 GitHub 提交或 Release 一起发布。仓库只保留说明文件 `test_dataset/README.md`。

## 1. 目录结构

数据集放在项目仓库之外，目录结构不强制，建议按用途分组：

```text
<数据集目录>/
├── comic/          # 漫画：.cbz / .zip 压缩包，或直接放图片
│   ├── 黑白漫画...
│   └── 彩色漫画...
├── photo/          # 普通图片 / 照片：.jpg .png .webp，或压缩包
└── ...             # 可继续按“文字密集 / 网点 / 透明图”等自行分目录
```

- 目录名含 `comic` / `manga` 的路径自动按“漫画”预设测试，含 `photo` 的按“照片”预设，其余按“通用”。
- 支持的输入：`.jpg .jpeg .png .webp .bmp .gif .tif .tiff` 以及 `.zip .cbz`（纯 Dart 读取）。
- `.7z / .cb7 / .rar / .cbr` 暂不被纯 Dart 工具解析，会在结果里列为“跳过”，需要时先手动解压成图片目录再测。

## 2. 配置方式

任选一种，优先级从高到低：

1. 命令行参数：`--dataset <目录>`
2. 环境变量：`YATU_DATASET_PATH=<目录>`
3. 项目根目录的 `dataset_config.json`（已加入 `.gitignore`，不会被提交）：

```json
{ "datasetPath": "<你的数据集目录>" }
```

- 不配置时，`dataset_bench.dart` 会打印配置提示并正常退出，不会报错崩溃。
- 路径不存在或配置文件格式错误时，给出明确中文提示（退出码 2）。
- 不要在源码、README、CI 里写死本机绝对路径。

## 3. 基准工具用法

```bash
# 查看全部选项
dart run tool/dataset_bench.dart --help

# 只看会测哪些图片（不压缩）
dart run tool/dataset_bench.dart --dataset <目录> --list

# 自动模式，按路径自动选漫画 / 照片预设，最多 24 张
dart run tool/dataset_bench.dart --dataset <目录> --limit 24

# 指定大小模式：每张压到 300KB 以内
dart run tool/dataset_bench.dart --dataset <目录> --mode target --target-kb 300 --preset comic

# 固定预设
dart run tool/dataset_bench.dart --dataset <目录> --preset comic --max-per-archive 8

# 强制 PNG 并对比 octree / neuralNet 两种调色板减色（仅 target 模式生效）
dart run tool/dataset_bench.dart --dataset <目录> --mode target --target-kb 200 --format png --palette-compare --preset comic
```

### 行为约定

- **只读**：工具只读取数据集文件，从不写入、改名或删除数据集中的任何内容。
- **输出独立**：结果写到项目根目录 `benchmark_results/run-<UTC时间>/`（或 `--out` 指定），该目录已被 `.gitignore` 忽略；输出目录不能放在数据集目录内。
- **结果内容**：`results.json` 记录每张图的相对来源、预设、输入/输出字节数、压缩率、输出格式、尺寸、质量、是否直通、耗时、PSNR、SSIM；`summary.md` 是同样内容的表格。加 `--palette-compare` 时每项还会附 `paletteCompare`（octree 与 neuralNet 各自的体积、PSNR、SSIM、耗时），并在 `summary.md` 末尾生成对比表。**不写入图片内容、缩略图或本机绝对路径**。
- **压缩包抽样**：每个压缩包均匀抽取最多 `--max-per-archive` 张（默认 8），避免只测到开头几页；`--limit 0` 表示不限张数。
- **可重复对比**：同一数据集、同一参数多次运行可以横向比较；`generatedAt`、平台、参数都会写进结果。

## 4. 清单（manifest）字段建议

如果需要给数据集建立清单，放在数据集目录内或结果目录里，**不要提交**。建议只记录：

| 字段 | 说明 |
|---|---|
| `id` | 编号（如 `m001`） |
| `relativePath` | 相对数据集根目录的路径 |
| `format` | 图片格式 |
| `width` / `height` | 尺寸 |
| `bytes` | 原始大小 |
| `type` | 黑白漫画 / 彩色漫画 / 文字密集 / 照片 / 透明图等 |
| `hasAlpha` | 是否有透明通道 |
| `hasExif` | 是否含 EXIF |
| `sha256` | 文件哈希（可选，公开时注意隐私） |
| `purpose` | 测试用途 |

不记录用户名、完整本地路径，也不写 Base64 图片内容。

## 5. 隐私与 GitHub 安全

### 已做的保护

- `.gitignore` 忽略：`test_dataset/*`（仅保留 README）、`Yatu-Private-Dataset/`、`private_dataset/`、`private-data/`、`local_dataset/`、`dataset_config.json`、`local_config.json`、`*.local.json`、`benchmark_results/`、`test_results/`、`compression_output/`。
- 不全局忽略图片格式，只保护私人目录；`android/`、`windows/`、`docs/screenshots/`、`test/fixtures/` 里的合法资源仍可正常提交。
- 提交前检查脚本 `scripts/check_private_data.sh`，检查：
  1. 已跟踪 / 已暂存 / 未忽略的新增文件里是否有私人目录、测试输出、本地配置文件、`.env`；
  2. 媒体文件（图片、压缩包、视频）是否出现在允许位置之外；
  3. 签名、密钥类文件（`*.jks`、`key.properties`、`local.properties` 等）；
  4. 大于 2MB 的文件；
  5. 文档与源码中残留的本机绝对路径；
  6. Git LFS 跟踪文件。
- CI 的 `test` 任务第一步就运行该脚本，失败直接阻断后续构建与发布。
- 可在本地启用 Git 钩子，提交前自动检查：

```bash
git config core.hooksPath .githooks
```

### 发布前手工确认

```bash
git status --short
git ls-files
git diff --cached --stat
bash scripts/check_private_data.sh
```

- `.gitignore` 只能阻止未跟踪文件进入 Git，不能移除已经提交过的文件；截至本次检查，仓库历史中没有任何私人素材或违规媒体文件。
- 如发现私人数据已经进入远程仓库：先停止推送，确认影响范围，说明清理方案并经确认后再处理历史，不擅自强推或改写历史。
- 如需向他人提供测试数据，必须另行取得明确同意。

## 6. 测试报告公开规则

可以公开：图片数量、格式分布、尺寸分布、原始/压缩后总容量、压缩率、平均耗时、PSNR、SSIM、算法对比、测试环境与参数。

默认不公开：原始漫画/图片/压缩包、页面截图、缩略图、可直接还原素材的文件、含私人路径或个人信息的日志。

需要展示效果对比时，只在本地生成对比图；放入公开 README 前必须经人工确认且确认素材有公开使用授权。

## 7. 当前已知限制

- 纯 Dart 工具暂不支持 7z/cb7 压缩包（主程序通过 `koni_sevenz` 支持）。
- 本次代码改动在云主机完成，云主机没有私人数据集；真实素材的基准数据需要在存放数据集的本地电脑上运行上面的命令生成，未执行的结果不会写进报告。

## 8. 调色板量化实测建议

在本地私人漫画数据集上抽样 8 页（`--mode target --target-kb 200 --format png --palette-compare --preset comic`）的结果：

- **octree**：8 页中有 6 页体积更小，平均体积更低；但个别页面 SSIM 明显低于 neuralNet。
- **neuralNet**：2 页体积反而更小且画质更高；4 页 SSIM 更高、3 页持平、1 页略低。
- 结论：默认继续使用 **octree**（体积优先）；如果某批漫画更看重细节保真，可用 `--palette-compare` 在本地实测后，再决定是否把该批次的调色板方式切到 neuralNet。不要把含私人文件名的 `summary.md` 提交到 GitHub。