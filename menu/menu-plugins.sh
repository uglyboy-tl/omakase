#!/usr/bin/env bash
# menu-plugins.sh - 插件页：第一项是「开关」子菜单，其后是声明了 menu_label 的插件
# 插件进不进这个页面由它自己的 plugin.conf 决定（menu_label 非空），系统不写死插件名。

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/ui.sh"
args.init "插件页：开关子菜单 + 列出带菜单标签的插件"
args.add_options "gui" "" "用 rofi（有图形会话时的默认）"
args.add_options "tui" "" "用 fzf"
args.process "$@"
ui_boot

# id 用 :toggles 而不是「开关」，免得和插件自己的 menu_label 撞名
ITEMS=(":toggles"$'\t'"开关")
while IFS=$'\t' read -r id label; do
  [ -n "$id" ] && ITEMS+=("$id"$'\t'"$label")
done < <(omakase plugin menu)

plugin_items() {
  local row
  for row in "${ITEMS[@]}"; do
    printf '%s\n' "${row#*$'\t'}"
  done
}

plugin_run_item() {
  local index="${2:--1}" row id
  [ "$index" -ge 0 ] || return 0
  row="${ITEMS[$index]:-}"
  [ -n "$row" ] || return 0
  id="${row%%$'\t'*}"
  if [ "$id" = ":toggles" ]; then
    "$OMAKASE_HOME/menu/menu-plugins-toggles.sh"
    return
  fi
  omakase plugin run "$id"
}

menu_loop "插件" plugin_items plugin_run_item
