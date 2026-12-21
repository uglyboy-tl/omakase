#!/usr/bin/env bash
# menu-toggles.sh - 功能开关页：列出「标签<TAB><空><TAB><空><TAB>开/关」（GUI 靠 rofi tab-stops 分列），选中即翻转

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/ui.sh"
page_boot "$@"

# 菜单项与 rows 同序：用行号回查 id，名称重名也不会取错
toggle_items() {
  local key label state
  while IFS=$'\t' read -r key label state; do
    case "$state" in 1) state=开 ;; *) state=关 ;; esac
    if [ "${SELECTOR_UI:-}" = gui ]; then
      # 前两个停靠点留空，状态靠第三个停靠点（960px）右对齐
      printf '%s\t\t\t%s\n' "$label" "$state"
    else
      # 终端不认 rofi 的 tab-stops：TUI 用行内分隔符，不做假分列
      printf '%s：%s\n' "$label" "$state"
    fi
  done < <(omakase plugin toggle --list)
}

toggle_run() {
  local choice="${1:-}" index="${2:--1}" rows row key target
  [ "$index" -ge 0 ] || return 0
  # 行号与 items 同序：取第 index 行的第一列
  rows="$(omakase plugin toggle --list)"
  _list_line_at row "$rows" "$index"
  key="${row%%$'\t'*}"
  [ -n "$key" ] || return 0
  # 以用户看到的开/关为准取反：后台同步可能刚改过 .toggle，不能拿它决定方向
  case "$choice" in
    *$'\t'开 | *：开) target=0 ;;
    *$'\t'关 | *：关) target=1 ;;
    *) return 0 ;;
  esac
  omakase plugin toggle "$key" "$target" > /dev/null || return 0
}

menu_loop "功能开关" toggle_items toggle_run
