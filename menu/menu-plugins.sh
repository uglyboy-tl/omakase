#!/usr/bin/env bash
# menu-plugins.sh - 插件页：列出声明了 menu_label 的插件，选中即 `omakase plugin run <id>`
# 插件进不进这个页面由它自己的 plugin.conf 决定（menu_label 非空），系统不写死插件名。

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/ui.sh"
args.init "插件页：列出带菜单标签的插件"
args.add_options "gui" "" "用 rofi（有图形会话时的默认）"
args.add_options "tui" "" "用 fzf"
args.process "$@"
ui_boot

ROWS=()
while IFS=$'\t' read -r id label; do
  [ -n "$id" ] && ROWS+=("$id"$'\t'"$label")
done < <(omakase plugin menu)

[ "${#ROWS[@]}" -gt 0 ] || {
  omakase notify -e "没有插件声明 menu_label，插件页是空的"
  exit 1
}

plugin_items() {
  local row
  for row in "${ROWS[@]}"; do
    printf '%s\n' "${row#*$'\t'}"
  done
}

plugin_run_item() {
  local index="${2:--1}" row id
  [ "$index" -ge 0 ] || return 0
  row="${ROWS[$index]:-}"
  [ -n "$row" ] || return 0
  id="${row%%$'\t'*}"
  [ -n "$id" ] || return 0
  omakase plugin run "$id"
}

menu_loop "插件" plugin_items plugin_run_item --root
