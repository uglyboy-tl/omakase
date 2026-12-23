#!/usr/bin/env bash
# menu-backend-config.sh - 单个后端选择页：展示 sys-backend 的选项并调用 --set
# 用法：menu-backend-config.sh <后端名> <标签> [界面选项]

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/page.sh"

_current() {
  local id label current
  while IFS=$'\t' read -r id label current; do
    [ "$id" = "$component" ] && {
      printf '%s' "${current:-无}"
      return 0
    }
  done < <(omakase sys-backend --list)
  printf '无'
}

component="${1:-}"
label="${2:-}"
if [ -z "$component" ] || [ -z "$label" ]; then
  printf '用法: menu-backend-config.sh <后端名> <标签> [界面选项]\n' >&2
  exit 1
fi
shift 2 || true
page_boot "$@"

current="$(_current)"
while true; do
  choices_text="$(omakase sys-backend --list "$component" 2> /dev/null)" || choices_text=""
  if [ -z "$choices_text" ]; then
    omakase notify -e "没有可用选项：$label" > /dev/null 2>&1 || true
    exit 1
  fi
  rc=0
  choice="$(ui_select -p "当前$label：${current:-无}" -d "$choices_text" -s "$current")" || rc=$?
  if [ "$rc" -eq "$UI_EXIT_ALL" ]; then
    exit "$UI_EXIT_ALL"
  fi
  if [ "$rc" -ne 0 ] || [ -z "$choice" ]; then
    exit 0
  fi
  if ! omakase sys-backend --set "$component" "$choice" > /dev/null; then
    omakase notify -e "设置失败：$label" > /dev/null 2>&1 || true
    continue
  fi
  current="$(_current)"
  omakase notify "已设置$label: $current" > /dev/null 2>&1 || true
done
