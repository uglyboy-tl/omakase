#!/usr/bin/env bash
# menu-theme.sh - 主题页：选一个主题，切换交给 `omakase ui-theme <名>`

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/ui.sh"
args.init "主题页：选一个主题"
args.add_options "gui" "" "用 rofi（有图形会话时的默认）"
args.add_options "tui" "" "用 fzf"
args.process "$@"
ui_boot

# 当前项只在切换后变，缓存在变量里：每轮少一次 omakase 子进程（约 14ms）。
current="$(omakase ui-theme --current)"
while true; do
  choice="$(select_ui \
    -p "当前主题：${current:-无}" \
    -d "$(omakase ui-theme --list)" \
    -s "$current" \
    -i "omakase ui-theme --preview {}")" || exit 0
  [ -n "$choice" ] || exit 0
  omakase ui-theme "$choice" || continue
  current="$choice"
done
