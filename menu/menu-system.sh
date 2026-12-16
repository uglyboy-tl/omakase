#!/usr/bin/env bash
# menu-system.sh - 系统页：按 pages.sh 的 system 分组列页，选中转给对应页

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/ui.sh"
source "${BASH_SOURCE[0]%/*}/pages.sh"
page_boot "系统页" "$@"

# 没有插件声明 menu_label 时不显示插件项，索引跟着变，所以列表先建好
_have_plugins=0
[ -z "$(omakase plugin menu)" ] || _have_plugins=1
SYSTEM_KEYS=()
SYSTEM_LABELS=()
for i in "${!MENU_SYSTEM_KEYS[@]}"; do
  key="${MENU_SYSTEM_KEYS[$i]}"
  if [ "$key" = plugins ] && [ "$_have_plugins" = 0 ]; then
    continue
  fi
  SYSTEM_KEYS+=("$key")
  SYSTEM_LABELS+=("${MENU_SYSTEM_LABELS[$i]}")
done

system_items() {
  printf '%s\n' "${SYSTEM_LABELS[@]}"
}

system_run() {
  local index="${2:--1}" key
  [ "$index" -ge 0 ] || return 0
  key="${SYSTEM_KEYS[$index]:-}"
  [ -n "$key" ] || return 0
  "$OMAKASE_HOME/menu/menu-$key.sh"
}

menu_loop "系统" system_items system_run
