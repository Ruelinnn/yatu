#!/usr/bin/env bash
# 私人测试数据与敏感文件检查：在提交前、CI 中运行，发现违规直接退出 1。
# 用法：bash scripts/check_private_data.sh
#
# 检查范围：已跟踪文件、暂存文件、未忽略的新增文件（即有可能被提交的文件）。
# 注意：.gitignore 只能拦住未跟踪文件；已经进入历史的文件要另行清理。
set -u

cd "$(dirname "$0")/.." || exit 2
fail=0

report() {
  echo "  [违规] $1" >&2
  fail=1
}

# 收集候选路径：已跟踪 + 已暂存 + 未忽略的未跟踪文件
collect_paths() {
  {
    git ls-files
    git diff --cached --name-only --diff-filter=ACMR
    git ls-files --others --exclude-standard
  } | sort -u
}

PATHS="$(collect_paths)"

# 1. 私人数据目录：除占位说明外一律禁止
while IFS= read -r p; do
  [ -z "$p" ] && continue
  case "$p" in
    test_dataset/README.md) continue ;;
    test_dataset/*|Yatu-Private-Dataset/*|private_dataset/*|private-data/*|local_dataset/*)
      report "私人数据目录中的文件不得入库：$p" ;;
    test_results/*|benchmark_results/*|compression_output/*)
      report "测试输出不得入库：$p" ;;
    */dataset_config.json|dataset_config.json|*/local_config.json|local_config.json|*.local.json|*.local.json)
      report "本地配置文件不得入库：$p" ;;
    .env|.env.*|*/.env|*/.env.*)
      report "环境变量文件不得入库：$p" ;;
  esac
done <<EOF
$PATHS
EOF

# 2. 图片、压缩包、视频等媒体文件：只允许出现在项目自身的合法位置
MEDIA_RE='\.(jpe?g|png|webp|gif|bmp|tiff?|avif|heic|heif|jxl|zip|cbz|cb7|cbr|7z|rar|tar|gz|xz|mp4|mov|mkv|webm|pdf)$'
while IFS= read -r p; do
  [ -z "$p" ] && continue
  if printf '%s' "$p" | grep -qiE "$MEDIA_RE"; then
    case "$p" in
      android/*|windows/*|docs/screenshots/*|test/fixtures/*|test_dataset/README.md)
        : ;;
      *)
        report "媒体文件不在允许位置（可能是私人素材）：$p" ;;
    esac
  fi
done <<EOF
$PATHS
EOF

# 3. 签名、密钥、Token
while IFS= read -r p; do
  [ -z "$p" ] && continue
  case "$p" in
    *.jks|*.keystore|*.p12|*.pem|*/key.properties|key.properties|*/local.properties|local.properties|*upload-keystore*|*google-services.json|*service-account*.json)
      report "签名/密钥类文件不得入库：$p" ;;
  esac
done <<EOF
$PATHS
EOF

# 4. 大文件（>2MB）：防止构建产物、数据集被顺手提交
while IFS= read -r p; do
  [ -z "$p" ] && continue
  [ -f "$p" ] || continue
  size=$(wc -c < "$p" 2>/dev/null || echo 0)
  if [ "$size" -gt 2097152 ]; then
    report "文件过大（$(($size / 1024))KB）：$p"
  fi
done <<EOF
$PATHS
EOF

# 5. 文档与源码中残留的本机绝对路径（Windows 盘符目录、macOS/Linux 个人目录）
LOCAL_PATH_RE='([A-Za-z]:\\\\Users|[A-Za-z]:\\\\Downloads|[A-Za-z]:/Users/|/home/[a-z][a-z0-9_-]+/|/Users/[A-Za-z][A-Za-z0-9_-]+/)'
while IFS= read -r p; do
  [ -z "$p" ] && continue
  case "$p" in
    *.md|*.dart|*.yaml|*.yml|*.gradle|*.kts|*.json|*.ps1|*.bat) ;;
    *) continue ;;
  esac
  [ -f "$p" ] || continue
  if grep -nIE "$LOCAL_PATH_RE" "$p" >/dev/null 2>&1; then
    report "含本机绝对路径：$p"
  fi
done <<EOF
$PATHS
EOF

# 6. Git LFS：项目不使用 LFS，发现即视为风险
if command -v git-lfs >/dev/null 2>&1; then
  if [ -n "$(git lfs ls-files 2>/dev/null)" ]; then
    report "检测到 Git LFS 跟踪的文件，请确认是否含私人素材"
  fi
fi

if [ "$fail" -eq 0 ]; then
  echo "私人数据检查通过：未发现违规文件。"
  exit 0
fi
echo "私人数据检查未通过：请移除上述文件或调整 .gitignore。" >&2
exit 1