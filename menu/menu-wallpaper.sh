#!/usr/bin/env bash
# menu-wallpaper.sh - 壁纸页：选一个风格，切换交给 `omakase ui-wallpaper <名>`

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/ui.sh"
ui_boot "$@"

while true; do
  current="$(omakase ui-wallpaper --current)"
  choice="$(select_ui \
    -p "当前壁纸：${current:-无}" \
    -d "$(omakase ui-wallpaper --list)" \
    -s "$current" \
    -i "omakase ui-wallpaper --preview {}")" || exit 0
  [ -n "$choice" ] || exit 0
  omakase ui-wallpaper "$choice" || continue
done
