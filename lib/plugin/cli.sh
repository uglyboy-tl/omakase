#!/usr/bin/env bash
# plugin/cli.sh - 插件引擎入口：子命令注册 + 别名扫描（实现都在 lib/plugin/ 下）

_self="$(readlink -f "${BASH_SOURCE[0]}")"
source "${_self%/*}/../core/import.sh"
unset _self

import core/args
import core/console

# 子命令按需加载（add_subcommand_from），按文件分组；壳只注册名字与说明。
# 定位 / 字段 / 状态 / 依赖在 common.sh，校验在 validate.sh。

plugin_cli() {
  args.name "omakase plugin"
  args.init "插件管理"
  args.add_options "version" "v" "显示版本"

  # list.sh
  args.add_subcommand_from plugin/list.sh list "列出发现的插件与状态" plugin_list_cli
  # query.sh
  args.add_subcommand_from plugin/query.sh menu "给菜单用的清单：一行一个「id<TAB>菜单标签」" plugin_menu_cli
  args.add_subcommand_from plugin/query.sh paths "第一方插件里某个文件的 id 与路径 paths <文件名>" plugin_paths_cli
  args.add_subcommand_from plugin/query.sh theme "主题渲染输入：active 插件的 render.conf 目标与模板校验和" plugin_theme_cli
  # info.sh
  args.add_subcommand_from plugin/info.sh info "展开一个插件的字段 info <id>" plugin_info_cli
  # manage.sh
  args.add_subcommand_from plugin/manage.sh enable "启用插件 enable <id>（校验 → 重建生成物 → 重载）" plugin_enable_cli
  args.add_subcommand_from plugin/manage.sh disable "停用插件 disable <id>" plugin_disable_cli
  args.add_subcommand_from plugin/manage.sh assemble "按启用列表重建装配产物" plugin_assemble_cli
  # run.sh
  args.add_subcommand_from plugin/run.sh run "执行插件 run <id> [参数…]（参数原样透传）" plugin_run_cli
  # toggle.sh
  args.add_subcommand_from plugin/toggle.sh toggle "开关：--list 列、--apply-all 重放、<id> [0|1] 翻转或设值" plugin_toggle_cli

  args.process "$@"
  args.has "-v" "--version" && {
    printf 'omakase plugin\n'
    return 0
  }
  import plugin/list.sh
  plugin_list_cli
}

# 直接执行（omakase plugin ...）时才跑入口；被 import 时只定义函数
# run 之后全是插件自己的参数：不经 args，原样交给插件（它才能收到 --status 这类选项）
if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  set -euo pipefail
  plugin_cli "$@"
fi
