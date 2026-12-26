# 架构与流程

## 目录职责

| 路径 | 说明 |
|---|---|
| `lib/core/` | 数据模型、ZIP 流式读写、7z 解码、单图压缩、压缩包批量处理、预览抽样 |
| `lib/services/` | 后台 Isolate 任务调度、取消与进度回报、Android 保存 |
| `lib/state/` | 设置持久化、文件队列、压缩任务状态 |
| `lib/theme/` | 配色、圆角、间距与中文无衬线回退字体 |
| `lib/ui/` | 首页、设置、预览、任务进度与结果页面 |
| `android/` | Android 原生工程与 MediaStore 保存单元测试 |
| `windows/` | Windows 桌面工程 |
| `test/` | 核心、压缩包、兼容性、健壮性、ZIP 与界面测试 |
| `scripts/` | 本地打包脚本 |
| `docs/` | 架构、流程、发布说明、Imgo 调研与画质评估记录；`docs/screenshots/` 为界面渲染截图 |
| `tool/` | 截图生成测试（不参与常规 CI 测试） |

## 单张图片压缩流程

1. 读取文件头尺寸（PNG / JPEG / GIF / BMP / WebP 的 VP8X、VP8、VP8L）；超过约 6400 万像素直接跳过并提示。
2. 解码图片，按 EXIF 方向旋正像素。
3. 在旋正前按白名单筛选 EXIF：总开关 `keepExif` 默认关闭；仅当开启、命中可选 `keepExifYear`（按拍摄年份筛选）且至少勾选一项时，才分别按 `keepExifTime`（拍摄时间）、`keepExifCamera`（相机参数）、`keepExifGps`（GPS）、`keepExifOther`（MakerNote/序列号/注释等）拷贝对应标签，方向标签重置为 `1`、缩略图移除；否则编码前清除 EXIF 与 ICC。原图含元数据但未全部允许保留时不做直通，重新编码以执行清理/筛选。JPEG 输出写回筛选后的 EXIF，PNG 编码不携带 EXIF。
4. 按内容预设选择长边上限、JPEG 质量、缩放插值与色度采样：
   - `general`：长边 1600、质量 82、4:2:0；
   - `photo`：长边 1920、质量 85、4:2:0，不做调色板减色；
   - `comic`：长边 1600、质量 85，体积允许时尝试 4:4:4。
5. 在「自动」「阅读优化」「指定大小」模式内编码；指定大小模式按体积在质量区间内搜索，仍超标则缩小尺寸重试。

## 压缩包处理与数据安全

- ZIP 使用自带的 `zip_io.dart` 流式读取与写入，校验 CRC32、条目大小与 ZIP64 边界；非图片条目分块原样搬运。
- 压缩后的图片以 `addCompactLike` 写回 ZIP：源条目原本是 Deflate 且新数据能继续压小时沿用 Deflate，否则不压缩存储（`addStoredLike`）；原样保留（未重编码）的条目直接按原压缩字节搬运，包内大小与源条目一致；透传原图片条目的 `modTime` / `modDate`。
- 每轮结果先写入 `.part` 临时文件，完成后替换正式输出；失败或取消时只清理 `.part` 临时文件。Windows 下目标被占用时先改名为 `.bak`（已有备份则用 `.bak.1`…）再换入；换入失败会尝试恢复，恢复失败时保留备份并在错误中给出路径，绝不自动删除 `.bak`。
- 7z 先转为临时 ZIP 再复用完整流程，转换 Isolate 监听异常与意外退出，避免界面卡死。

## 发布步骤

版本号格式为 `主版本.次版本.修订号+构建号`，标签为 `v主版本.次版本.修订号`：

- 修订号：兼容性修复、文案与小优化；
- 次版本：新增功能或调整默认行为；
- 主版本：数据结构、输出格式或交互发生不兼容的大改。

发布时同步修改 `pubspec.yaml`、`lib/core/app_info.dart`、`CHANGELOG.md` 与 `README.md`，再推送标签，由 GitHub Actions 在 Ubuntu 上完成版本号校验、静态分析、Flutter 测试、Android 原生单元测试，并构建 Windows / Android Release 后创建 Release。CI 中的 Windows / Android 仅验证构建成功，不包含真机安装与运行测试，发布前需人工验证。

## Android 正式签名

1. 本地生成密钥并妥善备份（丢失后无法覆盖升级）：

```bash
keytool -genkey -v -keystore android/app/upload-keystore.jks \
  -keyalg RSA -keysize 2048 -validity 10000 -alias upload
```

2. 在 GitHub 仓库 `Settings → Secrets and variables → Actions` 添加 4 个 Secret：
   `ANDROID_KEYSTORE_BASE64`（密钥文件的 Base64）、`ANDROID_KEYSTORE_PASSWORD`、`ANDROID_KEY_ALIAS`、`ANDROID_KEY_PASSWORD`。
3. 本地使用时可复制 `android/key.properties.example` 为 `android/key.properties` 并填写真实值；`key.properties` 与 `*.jks` 已被忽略，切勿提交。
4. 推送 `v*` 标签正式发布时必须配置完整 Secrets，缺失则 Android 任务失败并阻止发布；PR 与手动运行未配置时可回退调试签名（仅测试用）。CI 结束时会清理临时密钥文件。
