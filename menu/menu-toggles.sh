#!/usr/bin/env bash
# menu-toggles.sh - 开关页：列出「标签：开/关」，选中即翻转

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/ui.sh"
args.init "开关页：列出开关，选中即翻转"
args.add_options "gui" "" "用 rofi（有图形会话时的默认）"
args.add_options "tui" "" "用 fzf"
args.process "$@"
ui_boot

# 菜单项与 rows 同序：用行号回查键，标签重名也不会取错
toggle_items() {
  local key label state
  while IFS=$'\t' read -r key label state; do
    printf '%s：%s\n' "$label" "$state"
  done < <(omakase ui-toggle --list)
}

toggle_flip_item() {
  local index="${2:--1}" keys key
  [ "$index" -ge 0 ] || return 0
  mapfile -t keys < <(omakase ui-toggle --list | cut -f1)
  key="${keys[$index]:-}"
  [ -n "$key" ] || return 0
  omakase ui-toggle "$key" > /dev/null || return 0
}

menu_loop "开关" toggle_items toggle_flip_item
