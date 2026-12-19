# 本地测试数据集目录（占位）

这里只保留说明文件，**不要**把漫画、图片或压缩包放进来。真实测试素材放在项目仓库之外，通过 `YATU_DATASET_PATH` 或本地 `dataset_config.json` 指定。

```text
<数据集目录>/
├── comic/        # 漫画压缩包（cbz/zip）或漫画页面
├── photo/        # 普通图片或照片压缩包
└── ...           # 也可以继续按黑白/彩色/文字密集等自行分类
```

- 扫描与基准测试：`dart run tool/dataset_bench.dart --help`
- 隐私规则与清单格式：见 `docs/DATASET.md`
- 检查是否有私人素材被误加入 Git：`bash scripts/check_private_data.sh`

本目录除本说明外的所有内容都会被 `.gitignore` 忽略；提交前检查脚本也会阻止误提交。