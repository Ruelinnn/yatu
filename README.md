# 压图 · ZipSqueezer

本机运行的压缩包图片压缩工具，支持 Windows 与 Android。读取 `.zip`、`.cbz`、`.7z`、`.cb7`，按设定重新压缩其中图片并输出新压缩包。

当前版本：**2.1.0（构建 19）** · [更新日志](CHANGELOG.md) · [最新版本](https://github.com/Ruelinnn/yatu/releases/latest)

## 界面截图

以下截图由当前 1.2.2 源码在 Flutter 测试引擎中真实渲染生成（非 AI 绘图，也非真机/模拟器截屏）；其中“压缩包选择 / 压缩过程 / 压缩结果”使用固定演示数据，用于展示界面状态，不代表真实压缩产物。可通过 `flutter test tool/screenshot_capture_test.dart` 重新生成。

| 首页 | 压缩包选择 | 压缩目标设置 |
|---|---|---|
| ![首页](docs/screenshots/01-home.png) | ![压缩包选择](docs/screenshots/02-selection.png) | ![压缩目标设置](docs/screenshots/03-target-settings.png) |

| 压缩过程 | 压缩结果 | 设置页面（EXIF） |
|---|---|---|
| ![压缩过程](docs/screenshots/04-progress.png) | ![压缩结果](docs/screenshots/05-result.png) | ![设置页面](docs/screenshots/06-settings-exif.png) |

## 功能

- 批量选择多个压缩包，按顺序处理。
- 三种处理方式：自动、阅读优化、指定大小（5 / 3 / 2 / 1 MB 或自定义，1 KB–4096 MB）。
- 三种内容预设：通用、普通照片、普通漫画，按图片类型调整默认清晰度与缩放策略。
- 可选保留 EXIF（默认关闭）：开启后可分别勾选保留拍摄时间、相机参数、GPS 定位、其他扩展信息，并可按拍摄年份筛选；不勾选的字段一律丢弃，方向标签自动重置为 1；压缩后压缩包内图片条目的修改时间不变。
- 生效范围：每张图片不超过目标，或整个压缩包不超过目标。
- 输出图片格式：自动、JPEG、PNG；最大长边：自动、4096、2560、1920。
- 压缩前预览：按当前设置抽样试压最多 8 张，支持压缩后、原图、并排对比。
- 压缩包输出格式：跟随原名、ZIP、CBZ；默认输出到原压缩包所在目录。
- 结果页显示压缩前后大小、压缩率、逐张明细与失败原因，支持删除原压缩包（需二次确认）。
- 后台 Isolate 执行，显示总进度、当前文件与剩余时间，可随时取消。

## 内容预设

| 预设 | 自动模式默认值 | 适用场景 |
|---|---|---|
| 通用 | 长边 1600、质量 82、4:2:0 | 大多数压缩包，体积与清晰度均衡 |
| 普通照片 | 长边 1920、质量 85、4:2:0，不做调色板减色 | 照片集，保留较大尺寸与色彩过渡 |
| 普通漫画 | 长边 1600（原图长边 ≥ 2400 的高清原页 2560）、质量 85、统一基线 JPEG 4:2:0；原图已高压缩（如 WebP）时最低只降到质量 70，还压不小就原样保留 | 漫画、条漫、扫描件，轻度缩放使用 cubic 保留线条与文字 |

高级选项里手动设置最大长边时会覆盖预设默认值。预设与 EXIF 选项保存在本地设置中，下次启动继续生效；**任何预设都不会自动开启 EXIF 保留**，是否保留由用户在设置页明确选择。

### 保留 EXIF（默认关闭）

- 总开关默认关闭；关闭时重新编码会清除 EXIF 与 ICC 元数据。原图即使满足“可原样保留”条件，只要带有元数据也会重新编码清理。
- 开启后按白名单保留，四项独立控制：
  - **保留拍摄时间**（默认勾选）：`DateTime`、`DateTimeOriginal`、`DateTimeDigitized` 与对应时区/亚秒标签。
  - **保留相机参数**（默认勾选）：厂商/机型、曝光、光圈、ISO、焦距、镜头型号等拍摄参数。
  - **保留 GPS 定位**（默认不勾选）：拍摄地点经纬度。
  - **保留其他扩展信息**（默认不勾选）：厂商私有 MakerNote、设备/镜头序列号、用户注释等，隐私风险较高。
- **按拍摄年份筛选**：可选“不限年份”或具体年份；仅当拍摄年份匹配时才保留 EXIF，没有拍摄时间或年份不匹配的图片清除 EXIF。
- 未勾选的字段（如 GPS、序列号、MakerNote）不会写入输出；像素按原方向旋正后方向标签重置为 1，缩略图始终移除。
- JPEG 输出按上述规则写回筛选后的 EXIF；PNG 编码本身不携带 EXIF，仅通过 ZIP 条目时间保留文件时间。
- 保留 GPS 会连同拍摄位置一起写入输出文件，分享前请自行确认；压缩写回 ZIP 时透传原图片条目的 `modTime` / `modDate`。

## 支持格式

| 格式 | 状态 | 说明 |
|---|---|---|
| `.zip` / `.cbz` | 支持读写 | 流式读写，校验 CRC32 与条目大小，支持读取 ZIP64 |
| `.7z` / `.cb7` | 支持读入 | 纯 Dart 解码为临时 ZIP 后处理；不支持密码、分卷、PPMd / BCJ2 / bzip2 |
| `.rar` / `.cbr` | 不支持 | 需先转为 ZIP 或 7z |
| 加密、分卷 ZIP | 不支持 | 处理前报错 |
| JPEG / PNG / WebP / BMP / TIFF | 支持读入 | 可重新编码为 JPEG 或 PNG |
| GIF | 部分支持 | 动图原样保留，不重新编码 |

## 处理模式

- **自动**：按内容预设的长边与 JPEG 质量编码一次；重编码后体积变大时保留原图。
- **阅读优化**：不透明图统一为基线 JPEG（4:2:0），长边不超过 1600；默认清除 EXIF 与 ICC，开启保留 EXIF 时按勾选的白名单写回已修正方向的元数据；带透明像素的 PNG 保留透明通道。已符合条件（基线、4:2:0、无多余元数据、尺寸未超限）的 JPEG 原样复用。
- **指定大小**：JPEG 从质量 82 起试编码，超标时在下限质量与 82 之间按体积插值搜索，仍超标则缩小尺寸重试；PNG 先无损压缩，除照片预设外的不透明图可做调色板减色，仍超标则缩小尺寸。整包模式先扣除附件与结构开销，按张数平摊预算，未达标时最多重算 3 轮并如实提示。

## 使用方法

1. 首页选择一个或多个压缩包。
2. 选择压缩目标与内容类型，按需展开高级选项调整输出格式、最大长边与压缩包格式。
3. 可点击“预览”查看抽样压缩效果。
4. 点击“开始压缩”，等待完成。
5. 结果页查看明细、对比图片或分享；确认后可按需删除原压缩包。

## 安装

- **Windows（x64，64 位电脑）**：下载 `yatu-windows-x64-<版本>.zip`，完整解压后运行 `zip_squeezer.exe`，保留同目录 DLL 与 `data` 文件夹。
- **Android（arm64-v8a 架构手机/平板）**：下载 `yatu-android-arm64-v8a-<版本>.apk` 安装，适用绝大多数近年的 64 位安卓手机和平板；仅编 arm64 以减少安装包体积，不兼容老旧 32 位（armeabi-v7a）或 x86 模拟器。正式发布（推送 `v*` 标签）必须配置完整的仓库签名 Secrets，否则 CI 会阻止发布；PR 与手动运行未配置 Secrets 时回退为调试签名，仅适合个人测试与侧载。

## 技术说明

- 图片在内存中解码、校正 EXIF 方向、检测透明通道后按当前模式重编码；默认清除 EXIF / ICC，开启保留 EXIF 时仅按勾选的白名单写回对应标签，方向标签重置为 1，缩略图移除。原图含元数据但未全部允许保留时不做直通，避免元数据绕过清理。
- 压缩包采用流式读写，同一时刻只保留当前图片的解码数据；非图片条目分块原样搬运。
- 解码前读取文件头尺寸（PNG / JPEG / GIF / BMP / WebP），超过 6400 万像素时跳过并说明原因；解码器同步设置相同上限兜底。
- 每轮结果先写入 `.part` 临时文件，完成后替换正式输出；失败或取消时清理临时文件。Windows 下目标被占用时先改名备份再换入：换入失败会尝试恢复原文件；恢复也失败时保留 `.bak` 备份并在错误提示中给出完整路径，供手动恢复，绝不自动删除。
- 实际压缩效果取决于原图：高分辨率、低压缩率的图片收益明显；已高度压缩的小图通常变化很小。

## 构建

环境：Flutter 3.50.3；Android 需 JDK 17 与 Android SDK；Windows 需 Visual Studio（勾选“使用 C++ 的桌面开发”）。

```bash
flutter pub get
flutter analyze
flutter test

# Android（CI 使用 arm64）
flutter build apk --release --target-platform android-arm64

# Windows
flutter build windows --release
```

Windows 也可双击 `scripts/build_windows.bat`。Android 原生单元测试：

```bash
cd android
./gradlew :app:testDebugUnitTest
```

### 关于 CI 测试覆盖范围

GitHub Actions 中：

- **Ubuntu**：版本号一致性校验、`flutter analyze`、`flutter test`（Flutter 单元/组件测试）、`./gradlew :app:testDebugUnitTest`（Android 原生单元测试）。
- **Windows**：执行 `flutter build windows --release` 并打包 zip，仅验证能成功构建。
- **Android**：执行 `flutter build apk --release --target-platform android-arm64`，仅验证能成功构建；推送 `v*` 标签时必须使用正式签名 Secrets，缺失会阻止发布。
- **未包含**：Windows / Android 实际设备安装、启动与功能运行测试；这些需要在发布前人工验证。CI 构建成功不等于真机运行测试通过。

## 项目结构

```text
lib/
  core/       ZIP / 7z 读写、单图压缩、压缩包处理、预览抽样、数据模型
  services/   后台 Isolate 调度与 Android 保存
  state/      设置持久化、已选文件与任务状态
  theme/      配色、圆角、间距与中文回退字体
  ui/         首页、设置、预览、任务与结果页面
android/      Android 原生工程（MediaStore 保存与单元测试）
windows/      Windows 桌面工程
test/         核心、压缩包、兼容性、健壮性与界面测试
tool/         截图生成脚本、本地数据集基准工具 dataset_bench.dart
test_dataset/ 仅占位说明；私人测试素材放在仓库之外，不入库
docs/        架构、压缩流程、数据集说明与发布说明
scripts/     Windows 本地打包脚本、私人数据提交前检查脚本
.githooks/   可选的提交前钩子（git config core.hooksPath .githooks）
.github/      工作流、Issue / PR 模板、贡献与安全说明
```

主要依赖：`archive`、`image`、`koni_sevenz`、`file_picker`、`dynamic_color`、`share_plus`、`path_provider`、`shared_preferences`、`path`。更详细的流程与发布步骤见 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)。

## 版本规则

版本号采用 `主版本.次版本.修订号+构建号`，Git 标签为 `v主版本.次版本.修订号`：

- 修订号：兼容性修复、文案与小优化（如 `1.1.1`）。
- 次版本：新增功能或调整默认行为，向后兼容（如 `1.1.0`）。
- 主版本：数据结构、输出格式或交互发生不兼容的大改（如 `2.0.0`）。

每次发布同步更新 `pubspec.yaml`、`lib/core/app_info.dart`、`CHANGELOG.md`，并推送对应标签触发构建与 Release。

## 开发与测试

```bash
flutter analyze
flutter test

# 本地私人数据集基准（数据集放在仓库之外，只读，不进入 Git）
dart run tool/dataset_bench.dart --dataset <数据集目录> --limit 24
```

- 测试素材属于个人本地资料，**不放进仓库、不上传、不随 Release 发布**；仓库里只有占位说明 `test_dataset/README.md`。
- 数据集路径来自 `--dataset`、环境变量 `YATU_DATASET_PATH` 或本地 `dataset_config.json`（已忽略）；不配置时工具正常提示退出。
- 基准结果写到 `benchmark_results/`（已忽略），含每张图的体积、压缩率、耗时、PSNR、SSIM，不含图片内容与本机路径；纯 Dart 工具暂不解析 7z/cb7。
- 提交前运行 `bash scripts/check_private_data.sh`（或 `git config core.hooksPath .githooks` 启用提交前钩子），CI 的测试任务也会自动执行，拦截私人素材、密钥与大文件。
- 详细目录结构、清单字段与隐私规则见 [docs/DATASET.md](docs/DATASET.md)。

## 隐私

- 所有处理在本机完成，应用不联网、不上传文件。
- 默认在重新编码时清除 EXIF、ICC 等元数据；只有用户手动开启“保留 EXIF 信息”并勾选对应项目时才会保留相应字段（GPS、序列号、MakerNote 等默认不保留）。
- 仅在应用缓存目录与用户选择的输出位置读写文件。

## 已知限制

- 不支持 RAR / CBR、带密码压缩包与分卷压缩包；动图 GIF 不重新编码。
- 单张图片解码后超过 256 MB 会拒绝处理；非图片附件超过 1 GB 会拒绝处理；单张图片超过约 6400 万像素时跳过。
- 标准 ZIP 输出上限为 4 GB 与 65534 个条目。
- Android 选择文件时会复制到应用缓存，单次选择过大文件可能占用较多临时空间。
- EXIF 目前只在 JPEG 输出中写回；PNG 输出不携带 EXIF。透明图自动模式不做调色板减色，重编码后不变小会保留原图。
- 自动化测试在 Ubuntu 环境运行；Windows / Android 的 CI 仅验证构建，真机安装运行与漫画人工目检尚未包含在 CI 中。

## 许可证

[MIT License](LICENSE)
