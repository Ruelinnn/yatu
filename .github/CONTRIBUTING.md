# 贡献指南

本项目面向 Windows 与 Android。提交 Issue 或 Pull Request 前请先阅读本说明。

## 报告问题

- 使用 Issue 模板，注明应用版本、操作系统版本与设备型号。
- 说明复现步骤、期望结果与实际结果。
- 涉及具体文件时，仅说明压缩包格式、大致体积与图片格式；不要上传含隐私内容的文件、密码、密钥或本机路径日志。

## 开发环境

- Flutter 3.50.3（stable，对应 Dart 3.14.x）
- Android：JDK 17、Android SDK
- Windows：Visual Studio，勾选“使用 C++ 的桌面开发”

## 运行项目

```bash
flutter pub get
flutter run -d windows      # Windows 桌面
flutter run -d <device-id>  # Android 设备
```

## 测试与检查

```bash
flutter analyze
flutter test
```

修改 Android 原生代码时，额外运行：

```bash
cd android
./gradlew :app:testDebugUnitTest
```

提交前 `flutter analyze` 与全部测试应通过。

## 构建

```bash
# Android（与 CI 一致的 arm64 构建）
flutter build apk --release --target-platform android-arm64

# Windows
flutter build windows --release
```

Windows 也可直接运行仓库根目录的 `build_windows.bat`。

## 代码约定

- 核心逻辑位于 `lib/core/`，保持纯 Dart、可单元测试、不依赖界面。
- 界面代码位于 `lib/ui/`，圆角、间距与配色优先使用 `lib/theme/app_theme.dart` 中的常量。
- 注释使用简洁中文，说明算法原理、边界条件与平台差异，不保留修改过程或对话式说明。
- 修改压缩算法、格式解析、错误处理或平台原生代码时，补充对应正常与异常测试。
- 不要提交构建产物、签名文件、`key.properties`、`local.properties` 或其他本机文件。

## 版本规则

- 修订号（如 `1.1.1`）：缺陷修复、文案与小优化。
- 次版本（如 `1.1.0`）：新增功能或调整默认行为。
- 主版本（如 `2.0.0`）：输出格式、数据结构或交互的不兼容调整。

发布时同步更新 `pubspec.yaml`、`lib/core/app_info.dart` 与 `CHANGELOG.md` 的版本和构建号。

## 提交信息

使用 Conventional Commits：

- `feat: 新功能`
- `fix: 修复`
- `docs: 文档`
- `test: 测试`
- `refactor: 重构（不改变行为）`
- `chore: 配置或构建`

不要强制推送或改写已公开的提交历史。

## Pull Request

- 说明修改内容、原因与关联 Issue。
- 确认已运行静态检查与测试。
- 涉及界面改动时，附实际运行截图。

## 许可证

贡献内容按本项目的 MIT 许可证发布。
