#!/usr/bin/env bash
# menu-wallpaper.sh - 壁纸页：选一个风格，切换交给 `omakase ui-wallpaper <名>`

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/ui.sh"
args.init "壁纸页：选一个风格"
args.add_options "gui" "" "用 rofi（有图形会话时的默认）"
args.add_options "tui" "" "用 fzf"
args.process "$@"
ui_boot

# 当前项只在切换后变，缓存在变量里：每轮少一次 omakase 子进程（约 14ms）。
current="$(omakase ui-wallpaper --current)"
while true; do
  choice="$(select_ui \
    -p "当前壁纸：${current:-无}" \
    -d "$(omakase ui-wallpaper --list)" \
    -s "$current" \
    -i "omakase ui-wallpaper --preview {}")" || exit 0
  [ -n "$choice" ] || exit 0
  omakase ui-wallpaper "$choice" || continue
  current="$choice"
done
