#!/usr/bin/env bash
# menu-system-config.sh - 单个简单配置项的选择页：读当前值 → 选新值 → config set / reset
# 用法：menu-system-config.sh <键> <标签> <候选（一行一个）> [--gui|--tui]（由 pages.sh 的 config:<键> 分发调用）

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/ui.sh"

_has_choice() { # <值> [可选值...]
  local want="$1" value
  shift
  for value in "$@"; do
    [ "$value" = "$want" ] && return 0
  done
  return 1
}

_current() {
  omakase config "$key" 2> /dev/null || true
}

key="${1:-}"
label="${2:-}"
choices_text="${3:-}"
if [ -z "$key" ] || [ -z "$label" ] || [ -z "$choices_text" ]; then
  printf '用法: menu-system-config.sh <键> <标签> <候选（一行一个）> [--gui|--tui]\n' >&2
  exit 1
fi
mapfile -t choices <<< "$choices_text"
shift 3 || true
page_boot "$@"

current="$(_current)"
while true; do
  rc=0
  choice="$(select_ui --reset -p "当前$label：${current:-无}" -d "$choices_text" -s "$current")" ||
    rc=$?
  if [ "$rc" -eq "$MENU_EXIT_ALL" ]; then
    exit "$MENU_EXIT_ALL"
  fi
  if [ "$rc" -eq "$MENU_RESET" ]; then
    if omakase config reset "$key"; then
      current="$(_current)"
      omakase notify "已恢复默认$label: ${current:-无}" > /dev/null 2>&1 || true
    else
      omakase notify -e "恢复默认失败：$label" > /dev/null 2>&1 || true
    fi
    continue
  fi
  if [ "$rc" -ne 0 ] || [ -z "$choice" ]; then
    exit 0
  fi
  if ! _has_choice "$choice" "${choices[@]}"; then
    continue
  fi
  if ! omakase config set "$key" "$choice"; then
    omakase notify -e "设置失败：$label" > /dev/null 2>&1 || true
    continue
  fi
  current="$choice"
  omakase notify "已设置$label: $choice" > /dev/null 2>&1 || true
done
