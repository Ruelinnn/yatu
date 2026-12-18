# Imgo 与图片编码技术调研（面向 Yatu 1.2.2）

调研对象：[meowtec/imgo](https://github.com/meowtec/imgo)（已浅克隆其仓库核对源码与依赖）。本文只做技术评估，1.2.2 不引入任何新原生依赖。

## 1. Imgo 的技术栈

- 桌面端使用 Tauri（Rust + 系统 WebView），网页版把同一套 Rust 压缩核心编译成 WASM。
- 核心在 `crates/minifier`，依赖：`mozjpeg 0.10.13`（JPEG）、`oxipng 10.2.1`（PNG 无损优化）、`imagequant 4.4.1`（调色板量化）、`image 0.25`（解码/缩放）、`webp`（项目 fork）、`jpegxl-rs`、`libheif`。
- EXIF 处理：从 JPEG APP1 / WebP EXIF 块中提取 TIFF 负载，只修正宽高标签后写回 APP1（`crates/minifier/src/exif.rs`），并不做按字段的隐私筛选。
- 自动模式：按 JPEG/PNG 等多种编码结果择优，PNG 量化后再经 oxipng 优化。

## 2. 分项研究

### 2.1 JPEG：MozJPEG

- 收益预期：MozJPEG 在相近视觉质量下通常比 libjpeg 基线的文件更小（尤其渐进式 Huffman 表优化、trellis 量化），同体积下保留更多高频细节，对漫画线条/文字有利；具体幅度随图片而变，Imgo 仓库未提供可直接引用的统一对比数据。
- 代价：需要把 Rust/C 编进 Android arm64 与 Windows x64；可用 `cargokit`/FFI，但会显著增加工程复杂度与包体积（通常每 ABI 数 MB 级），构建链需要 NDK、MSVC 与 Rust 工具链。
- 速度/内存：预期编码慢于当前纯 Dart `image` 基线编码器，内存取决于 mozjpeg 的缓冲区，需真实基准验证。
- 兼容性：MozJPEG 输出标准 baseline/progressive JPEG，Android/Windows 解码兼容；Yatu 的“阅读优化”要求 baseline + 4:2:0，可与 MozJPEG 参数配合，但要实测。

### 2.2 PNG：调色板量化

- Imgo 使用 `imagequant`（libimagequant 的 Rust 绑定），配合 `oxipng` 做无损筛选；Yatu 当前用 `image` 包的 `quantize`（256/16 色，octree / neuralNet），并对不透明图做减色。
- 潜在收益：imagequant 在彩色渐变、透明边缘的调色板分配与抖动上通常更成熟；但同样需要原生依赖。
- 纯 Dart 可做的低风险改进：调整减色档位、对黑白漫画优先灰度/少量色、评估抖动开关；需用本仓库 `test/quality_test.dart` 样本量化对比，不能只凭主观判断。

### 2.3 缩放：Lanczos

- Imgo 的 Rust `image` 提供高质量滤波器（含 Lanczos）；Yatu 当前按预设使用 `image` 包的 cubic / linear 等插值（见 `target_compressor.dart` 的 `_resize`）。
- Yatu 漫画预设已经在轻度缩放时用 cubic 保住文字线条；切到 Lanczos 主要减少大幅缩放时的锯齿与振铃，但纯 Dart 实现计算量更高，需对比编码时间与体积。
- 建议：先用 `test/quality_test.dart` 扩展缩放场景（含透明图缩放到非整数比例），确认 PSNR/SSIM 与人工目检后再决定是否改默认插值，不贸然改动。

### 2.4 智能压缩策略

- Imgo 的自动模式是多编码器试压取小；Yatu 1.2.2 的自动模式是按内容预设固定质量/长边，并在漫画预设优先试 4:4:4。
- 可在不引入原生库前提下继续做：检测已高度压缩的 JPEG（尺寸小、质量高、量化表密集）直接保留；小尺寸图片（长边低于阈值）跳过重编码；透明图与灰度线稿分别选 PNG 量化档位。这些需逐个用真实样本验证，1.2.2 不扩大行为变更范围。

## 3. 引入方式与成本对比

| 候选 | 需要 FFI/原生 | Android arm64 | Windows x64 | 包体积/维护成本 | 许可证注意 | 结论 |
|---|---|---|---|---|---|---|
| MozJPEG | 是（Rust/C） | 需 NDK 构建 | 需 MSVC 构建 | 高 | mozjpeg 为 IJG/BSD 类许可证，需随包附带声明 | 暂不引入，先做基准分支 |
| imagequant | 是（Rust/C） | 需 NDK | 需 MSVC | 高 | 需核对 libimagequant 许可证并附带声明 | 暂不引入 |
| oxipng | 是（Rust） | 需 NDK | 需 MSVC | 高 | MIT | 暂不引入 |
| Lanczos 缩放 | 可纯 Dart 或原生 | 纯 Dart 可 | 纯 Dart 可 | 低～中 | image 包同许可证 | 先基准再决定 |
| 策略优化 | 否 | 直接可用 | 直接可用 | 低 | 无新增 | 可逐步做 |

注：以上许可证为仓库依赖的常见声明，正式引入前需逐项复核 LICENSE 文本并在发行物中附带。

## 4. 对 Yatu 的建议

1. 1.2.2 保持纯 Dart 架构，不更换编码器；先完成 4:4:4 编码结果复用、EXIF 白名单隐私清理、输出替换安全等确定性改进。
2. 以 `test/quality_test.dart` 的合成样本为基线，后续在独立实验分支用相同样本对比 MozJPEG / imagequant 的体积、PSNR/SSIM、耗时和内存；达到可量化收益再评估 FFI 方案。
3. 若未来引入原生库，优先考虑独立构建产物 + 运行时能力检测与纯 Dart 回退，避免三端（Windows/Android/未来平台）构建链一次性绑定。
