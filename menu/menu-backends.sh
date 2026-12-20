#!/usr/bin/env bash
# menu-backends.sh - 系统页 > 后端子菜单：列出后端域，进入单个后端选择页

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/ui.sh"
source "${BASH_SOURCE[0]%/*}/pages.sh"
page_boot "$@"

backend_items() {
  local id label current
  while IFS=$'\t' read -r id label current; do
    [ -n "$id" ] || continue
    printf '%s\t%s\n' "$label" "${current:-无}"
  done < <(omakase backend)
}

backend_run() {
  local index="${2:--1}" row id label current
  [ "$index" -ge 0 ] || return 0
  row="$(omakase backend | sed -n "$((index + 1))p")"
  [ -n "$row" ] || return 0
  IFS=$'\t' read -r id label current <<< "$row"
  "$OMAKASE_HOME/menu/menu-backend-config.sh" "$id" "$label"
}

menu_loop "后端" backend_items backend_run
