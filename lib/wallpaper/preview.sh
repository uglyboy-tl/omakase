#!/usr/bin/env bash
# preview.sh - 输出某风格用于预览的图片路径（固定取 12 点图）；找不到时无输出
# 用法: preview.sh <风格> <图源目录>（调用方手里已有目录，无需自己解析配置）

set -euo pipefail

style="${1:-}"
base="${2:-}"
[ -n "$style" ] && [ -n "$base" ] || exit 0

for ext in jpg png; do
  img="$base/$style/12.$ext"
  if [ -f "$img" ]; then
    printf '%s' "$img"
    exit 0
  fi
done
exit 0
