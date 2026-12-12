#!/usr/bin/env bash
# plugin.sh - 插件引擎：目录 / 扫描 / 状态 / 装配 / 别名 / 命令行（子模块在 lib/plugin/）

# import.sh 自己有重入保护：同进程里已加载就直接返回，子进程里重新装
_self="$(readlink -f "${BASH_SOURCE[0]}")"
source "${_self%/*}/core/import.sh"
unset _self

import core/args
import core/console

# 五个子模块各自持有自己的状态与依赖：scan（目录与发现）→ state（启停）→ assemble（产物）
# → alias（子命令注册）→ run（执行）
import plugin/run
import plugin/toggle

plugin_cli() {
  args.name "omakase plugin"
  args.init "插件管理"
  args.add_subcommand list "列出发现的插件与状态" plugin_list_cli
  args.add_subcommand menu "给菜单用的清单：一行一个「id<TAB>菜单标签」" plugin_menu_cli
  args.add_subcommand info "展开一个插件的字段 info <id>" plugin_info_cli
  args.add_subcommand enable "启用插件 enable <id>（校验 → 重建生成物 → 重载）" plugin_enable_cli
  args.add_subcommand disable "停用插件 disable <id>" plugin_disable_cli
  args.add_subcommand render "按启用列表重建装配产物" plugin_render_cli
  args.add_subcommand paths "每个插件里某个文件的 id 与路径 paths <文件名>" plugin_paths_cli
  args.add_subcommand run "执行插件 run <id> [参数…]（参数原样透传）" plugin_run_cli
  args.add_subcommand toggle "开关：--list 列、--apply-all 重放、<id> [0|1] 翻转或设值" plugin_toggle_cli

  [ $# -gt 0 ] || {
    plugin_list_cli
    return
  }
  args.process "$@"
}

# shellcheck disable=SC2120 # 无动作时直接调它，不传参数；保留 "$@" 让 -h 可用
plugin_list_cli() {
  args.init "列出发现的插件与状态"
  args.add_options "EXAMPLE" "" "bundled / enabled / disabled / blocked"
  args.process "$@"

  local id state deps
  while IFS= read -r id; do
    state="$(plugin_state "$id")"
    deps="$(plugin_missing_deps "$id")"
    printf '%-12s %-8s %s' "$id" "$state" "$(plugin_field "$id" name)"
    plugin_kinds_has "$id" toggle && printf '  [开关 %s]' "$(state_mark "$(plugin_toggle_state "$id")")"
    [ -n "$deps" ] && printf '（缺 %s）' "$deps"
    plugin_shadows_first_party "$id" && printf '  [覆盖第一方]'
    printf '\n'
  done < <(plugin_ids)

  # 有声明但没能采纳的目录：不列出来就永远不知道它为何没生效
  local bad
  while IFS= read -r bad; do
    [ -n "$bad" ] && printf '! %s\n' "$bad" >&2
  done < <(plugin_bad_dirs)
  return 0
}

plugin_menu_cli() {
  args.init "给菜单用的插件清单：一行一个 id<TAB>菜单标签"
  args.process "$@"

  local id
  while IFS= read -r id; do
    printf '%s\t%s\n' "$id" "$(plugin_field "$id" menu_label)"
  done < <(plugin_menu_ids)
}

plugin_info_cli() {
  args.init "展开一个插件的字段"
  args.add_options "ARG" "id" "插件 id"
  args.process "$@"
  # shellcheck disable=SC2155 # nameref 拆两句会变成给目标赋值
  declare -n pos=$(args.args)
  local id="${pos[0]:-}"
  if ! plugin_dir "$id" > /dev/null; then
    console.stderr "未知插件：${id:-<空>}"
    return 1
  fi

  printf 'id          %s\n' "$id"
  printf '名称        %s\n' "$(plugin_field "$id" name)"
  printf '说明        %s\n' "$(plugin_field "$id" description)"
  printf '状态        %s\n' "$(plugin_state "$id")"
  local kinds modules
  kinds="$(plugin_kinds "$id" | tr '\n' ' ')"
  printf '槽位        %s\n' "${kinds% }"
  if plugin_kinds_has "$id" bar-widget; then
    modules="$(grep -o '^\[module/[^]]*\]' "$(plugin_dir "$id")/polybar.ini" 2> /dev/null |
      sed 's/^\[module\///; s/\]$//' | tr '\n' ' ' || true)"
    printf 'bar 模块    %s\n' "${modules% }"
  fi
  [ -n "$(plugin_field "$id" bin)" ] && printf '实现        %s\n' "$(plugin_field "$id" bin)"
  [ -n "$(plugin_field "$id" requires)" ] && printf '依赖        %s\n' "$(plugin_field "$id" requires)"
  local toggle_deps
  toggle_deps="$(plugin_toggle_deps "$id" 2> /dev/null)"
  [ -n "$toggle_deps" ] && printf '开关依赖    %s\n' "$toggle_deps"
  local alias_of
  alias_of="$(plugin_field "$id" alias)"
  [ -z "$alias_of" ] || printf '别名        %s\n' "$alias_of"
  printf '目录        %s\n' "$(plugin_dir "$id")"
  local problems
  if problems="$(plugin_validate "$id")"; then
    printf '校验        通过\n'
  else
    printf '校验        有问题\n'
    printf '%s' "$problems" | sed 's/^/            /'
  fi
}

plugin_enable_cli() {
  args.init "启用插件：校验 → 写入启用列表 → 重建生成物 → 重载"
  args.add_options "ARG" "id" "插件 id"
  args.process "$@"
  # shellcheck disable=SC2155 # nameref 拆两句会变成给目标赋值
  declare -n pos=$(args.args)
  local id="${pos[0]:-}"
  [ -n "$id" ] || {
    console.stderr "用法: omakase plugin enable <id>"; return 1
  }
  plugin_enable "$id" || return 1
  printf '已启用 %s\n' "$id"
}

plugin_disable_cli() {
  args.init "停用插件：从启用列表移除 → 重建生成物 → 重载"
  args.add_options "ARG" "id" "插件 id"
  args.process "$@"
  # shellcheck disable=SC2155 # nameref 拆两句会变成给目标赋值
  declare -n pos=$(args.args)
  local id="${pos[0]:-}"
  [ -n "$id" ] || {
    console.stderr "用法: omakase plugin disable <id>"; return 1
  }
  plugin_disable "$id" || return 1
  printf '已停用 %s\n' "$id"
}

plugin_render_cli() {
  args.init "按启用列表重建装配产物（polybar 模块 / sxhkd 键位）"
  args.process "$@"
  plugin_render
}

plugin_paths_cli() {
  args.init "每个插件目录里某个文件的 id 与路径（安装器用）"
  args.add_options "ARG" "文件名" "如 bindings.sxhkd"
  args.process "$@"
  # shellcheck disable=SC2155 # nameref 拆两句会变成给目标赋值
  declare -n pos=$(args.args)
  local name="${pos[0]:-}"
  [ -n "$name" ] || {
    console.stderr "用法: omakase plugin paths <文件名>"; return 1
  }
  plugin_paths_with_id "$name"
}

# run 之后全是插件自己的参数：不经 args，原样交给插件（它才能收到 --status 这类选项）
plugin_run_cli() {
  plugin_run "$@"
}

# 直接执行（omakase plugin ...）时才跑入口；被 import 时只定义函数
if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  set -euo pipefail
  plugin_cli "$@"
fi
