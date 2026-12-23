#!/usr/bin/env bash
# menu-backends.sh - 系统页 > 后端子菜单：列出后端，进入单个后端选择页

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/page.sh"
page_boot "$@"

_backend_rows() {
  omakase sys-backend --list
}

backend_items() {
  local id label current
  while IFS=$'\t' read -r id label current; do
    [ -n "$id" ] || continue
    printf '%s\t%s\n' "$label" "${current:-无}"
  done < <(_backend_rows)
}

backend_run() {
  local index="${2:--1}" rows row id label current
  [ "$index" -ge 0 ] || return 0
  rows="$(_backend_rows)"
  ui_line_at row "$rows" "$index"
  [ -n "$row" ] || return 0
  IFS=$'\t' read -r id label current <<< "$row"
  "$OMAKASE_HOME/menu/menu-backend-config.sh" "$id" "$label"
}

page_loop "后端" backend_items backend_run
