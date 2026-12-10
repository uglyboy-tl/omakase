#!/usr/bin/env bash
# menu-wallpaper.sh - 壁纸页：选一个风格，切换交给 `omakase ui-wallpaper <名>`

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/ui.sh"
args.init "壁纸页：选一个风格"
args.add_options "gui" "" "用 rofi（有图形会话时的默认）"
args.add_options "tui" "" "用 fzf"
args.process "$@"
ui_boot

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
