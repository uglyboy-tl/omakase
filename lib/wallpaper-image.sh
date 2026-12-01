#!/usr/bin/env bash
# wallpaper-image.sh - 输出某个壁纸风格用于预览的图片路径（固定取 12 点图）；找不到时无输出

set -euo pipefail

source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/bootstrap.sh"
source "$OMAKASE_HOME/lib/wallpaper.sh"

style="${1:-}"
dir="$WALLPAPER_DIR/$style"

for ext in jpg png; do
  img="$dir/12.$ext"
  if [ -f "$img" ]; then
    printf '%s' "$img"
    exit 0
  fi
done
exit 0
