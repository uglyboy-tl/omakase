#!/usr/bin/env bash
# menu-toggles.sh - 开关页：列出「标签：开/关」，选中即翻转

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/ui.sh"
args.init "开关页：列出开关，选中即翻转"
args.add_options "gui" "" "用 rofi（有图形会话时的默认）"
args.add_options "tui" "" "用 fzf"
args.process "$@"
ui_boot

# 菜单项与 rows 同序：用行号回查 id，名称重名也不会取错
toggle_items() {
  local key label state
  while IFS=$'\t' read -r key label state; do
    case "$state" in 1) state=开 ;; *) state=关 ;; esac
    printf '%s：%s\n' "$label" "$state"
  done < <(omakase plugin toggle --list)
}

toggle_flip_item() {
  local index="${2:--1}" key
  [ "$index" -ge 0 ] || return 0
  # 行号与 items 同序：取第 index+1 行的第一列（不建整张表，与 menu-plugins.sh 同一写法）
  key="$(omakase plugin toggle --list | sed -n "$((index + 1))p" | cut -f1)"
  [ -n "$key" ] || return 0
  omakase plugin toggle "$key" > /dev/null || return 0
}

menu_loop "开关" toggle_items toggle_flip_item
