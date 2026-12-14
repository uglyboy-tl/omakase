#!/usr/bin/env bash
# menu-terminal-font.sh - 终端字体页：选一个等宽字体，切换交给 `omakase ui-terminal-font <名>`

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/ui.sh"
args.init "终端字体页：选一个等宽字体"
args.add_options "gui" "" "用 rofi（有图形会话时的默认）"
args.add_options "tui" "" "用 fzf"
args.process "$@"
ui_boot

# 当前项只在切换后变，缓存在变量里：每轮少一次 omakase 子进程（约 14ms）。
current="$(omakase ui-terminal-font --current)"
while true; do
  choice="$(select_ui \
    -p "当前字体：${current:-无}" \
    -d "$(omakase ui-terminal-font --list)" \
    -s "$current" \
    -i "omakase ui-terminal-font --preview {}")" || exit 0
  [ -n "$choice" ] || exit 0
  omakase ui-terminal-font "$choice" || continue
  current="$choice"
done
