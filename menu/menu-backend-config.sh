#!/usr/bin/env bash
# menu-backend-config.sh - 单个后端域选择页：读当前值 → 选可用值 → omakase backend <域> <值> / --reset
# 用法：menu-backend-config.sh <域名> <标签> [--gui|--tui]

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
  local id label current
  while IFS=$'\t' read -r id label current; do
    [ "$id" = "$domain" ] && {
      printf '%s' "${current:-无}"
      return 0
    }
  done < <(omakase backend)
  printf '无'
}

domain="${1:-}"
label="${2:-}"
if [ -z "$domain" ] || [ -z "$label" ]; then
  printf '用法: menu-backend-config.sh <域名> <标签> [--gui|--tui]\n' >&2
  exit 1
fi
shift 2 || true
page_boot "$@"

current="$(_current)"
while true; do
  choices_text="$(omakase backend "$domain" 2> /dev/null)" || choices_text=""
  if [ -z "$choices_text" ]; then
    omakase notify -e "没有可用后端：$label" > /dev/null 2>&1 || true
    exit 1
  fi
  mapfile -t choices <<< "$choices_text"
  rc=0
  choice="$(select_ui --reset -p "当前$label：${current:-无}" -d "$choices_text" -s "$current")" ||
    rc=$?
  if [ "$rc" -eq "$MENU_EXIT_ALL" ]; then
    exit "$MENU_EXIT_ALL"
  fi
  if [ "$rc" -eq "$MENU_RESET" ]; then
    if omakase backend --reset "$domain"; then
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
  if ! omakase backend "$domain" "$choice"; then
    omakase notify -e "设置失败：$label" > /dev/null 2>&1 || true
    continue
  fi
  current="$choice"
  omakase notify "已设置$label: $choice" > /dev/null 2>&1 || true
done
