#!/usr/bin/env bash
# menu-plugins.sh - 插件页：列出未归属到其它页面的插件菜单项（归属在 plugins/menu.conf）

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/page.sh"
source "${BASH_SOURCE[0]%/*}/layout.sh"
page_boot "$@"

plugin_items() {
  local id label
  while IFS=$'\t' read -r id label; do
    [ -n "$id" ] && printf '%s\n' "$label"
  done < <(layout_plugin_menu_remaining)
}

plugin_run() {
  local index="${2:--1}" rows row id
  [ "$index" -ge 0 ] || return 0
  rows="$(layout_plugin_menu_remaining)"
  ui_line_at row "$rows" "$index"
  id="${row%%$'\t'*}"
  [ -n "$id" ] || return 0
  omakase plugin run "$id"
}

page_loop "插件" plugin_items plugin_run
