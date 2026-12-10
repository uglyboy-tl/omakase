#!/usr/bin/env bash
# menu-font.sh - 字体页：选一个字体，切换交给 `omakase ui-font <名>`

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/ui.sh"
args.init "字体页：选一个字体"
args.add_options "gui" "" "用 rofi（有图形会话时的默认）"
args.add_options "tui" "" "用 fzf"
args.process "$@"
ui_boot

while true; do
  current="$(omakase ui-font --current)"
  choice="$(select_ui \
    -p "当前字体：${current:-无}" \
    -d "$(omakase ui-font --list)" \
    -s "$current" \
    -i "omakase ui-font --preview {}")" || exit 0
  [ -n "$choice" ] || exit 0
  omakase ui-font "$choice" || continue
done
