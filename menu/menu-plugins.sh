#!/usr/bin/env bash
# menu-plugins.sh - 插件页：列出未归属到其它页面的插件菜单项（归属在 plugins/menu.conf）

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/ui.sh"
source "${BASH_SOURCE[0]%/*}/pages.sh"
page_boot "$@"

plugin_items() {
  local id label
  while IFS=$'\t' read -r id label; do
    [ -n "$id" ] && printf '%s\n' "$label"
  done < <(menu_plugin_menu_remaining)
}

plugin_run() {
  local index="${2:--1}" rows row id
  [ "$index" -ge 0 ] || return 0
  rows="$(menu_plugin_menu_remaining)"
  _list_line_at row "$rows" "$index"
  id="${row%%$'\t'*}"
  [ -n "$id" ] || return 0
  omakase plugin run "$id"
}

menu_loop "插件" plugin_items plugin_run
