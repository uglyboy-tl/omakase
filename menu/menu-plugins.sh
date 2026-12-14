#!/usr/bin/env bash
# menu-plugins.sh - 插件页：列出声明了 menu_label 的插件
# 插件进不进这个页面由它自己的 plugin.conf 决定（menu_label 非空），系统不写死插件名。

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/ui.sh"
args.init "插件页：列出带菜单标签的插件"
args.add_options "gui" "" "用 rofi（有图形会话时的默认）"
args.add_options "tui" "" "用 fzf"
args.process "$@"
ui_boot

# items 与 handler 各查一次数据源，不共享变量：menu_loop 用命令替换取 items，
# 那是子 shell，在里面填的数组传不回来。
plugin_items() {
  omakase plugin menu | cut -f2-
}

plugin_run_item() {
  local index="${2:--1}" id
  [ "$index" -ge 0 ] || return 0
  # 行号与 items 同序：取第 index+1 行的第一列
  id="$(omakase plugin menu | sed -n "$((index + 1))p" | cut -f1)"
  [ -n "$id" ] || return 0
  omakase plugin run "$id"
}

menu_loop "插件" plugin_items plugin_run_item
