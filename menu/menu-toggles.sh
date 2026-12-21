#!/usr/bin/env bash
# menu-toggles.sh - 功能开关页：列出「标签<TAB><空><TAB><空><TAB>开/关」（GUI 靠 rofi tab-stops 分列），选中即翻转

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/page.sh"
page_boot "$@"

# 菜单项与 rows 同序：用行号回查 id，名称重名也不会取错
toggle_items() {
  local key label state
  while IFS=$'\t' read -r key label state; do
    case "$state" in 1) state=开 ;; *) state=关 ;; esac
    ui_format_row "$label" "$state"
  done < <(omakase plugin menu --toggles)
}

toggle_run() {
  local choice="${1:-}" index="${2:--1}" rows row key target
  [ "$index" -ge 0 ] || return 0
  # 行号与 items 同序：取第 index 行的第一列
  rows="$(omakase plugin menu --toggles)"
  ui_line_at row "$rows" "$index"
  key="${row%%$'\t'*}"
  [ -n "$key" ] || return 0
  # 以用户看到的开/关为准取反：后台同步可能刚改过 .toggle，不能拿它决定方向
  case "$choice" in
    *开) target=0 ;;
    *关) target=1 ;;
    *) return 0 ;;
  esac
  omakase plugin toggle "$key" "$target" > /dev/null || return 0
}

page_loop "功能开关" toggle_items toggle_run
