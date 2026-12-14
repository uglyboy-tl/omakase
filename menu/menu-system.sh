#!/usr/bin/env bash
# menu-system.sh - 系统页：快捷键 / 终端字体 / 插件 / 开关

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/ui.sh"
args.init "系统页：快捷键 / 终端字体 / 插件 / 开关"
args.add_options "gui" "" "用 rofi（有图形会话时的默认）"
args.add_options "tui" "" "用 fzf"
args.process "$@"
ui_boot

# 没有插件声明 menu_label 时不显示插件项，索引也跟着变，所以列表要建好再取
ITEMS=()
ITEMS+=(快捷键)
ITEMS+=(终端字体)
[ -z "$(omakase plugin menu)" ] || ITEMS+=(插件)
ITEMS+=(开关)

system_items() {
  printf '%s\n' "${ITEMS[@]}"
}

system_run_item() {
  local index="${2:--1}" item
  [ "$index" -ge 0 ] || return 0
  item="${ITEMS[$index]:-}"
  case "$item" in
    快捷键) "$OMAKASE_HOME/menu/menu-keys.sh" ;;
    终端字体) "$OMAKASE_HOME/menu/menu-terminal-font.sh" ;;
    插件) "$OMAKASE_HOME/menu/menu-plugins.sh" ;;
    开关) "$OMAKASE_HOME/menu/menu-toggles.sh" ;;
  esac
}

menu_loop "系统" system_items system_run_item
