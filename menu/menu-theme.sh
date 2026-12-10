#!/usr/bin/env bash
# menu-theme.sh - 主题页：选一个主题，切换交给 `omakase ui-theme <名>`

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/ui.sh"
args.init "主题页：选一个主题"
args.add_options "gui" "" "用 rofi（有图形会话时的默认）"
args.add_options "tui" "" "用 fzf"
args.process "$@"
ui_boot

while true; do
  current="$(omakase ui-theme --current)"
  choice="$(select_ui \
    -p "当前主题：${current:-无}" \
    -d "$(omakase ui-theme --list)" \
    -s "$current" \
    -i "omakase ui-theme --preview {}")" || exit 0
  [ -n "$choice" ] || exit 0
  omakase ui-theme "$choice" || continue
done
