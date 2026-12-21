#!/usr/bin/env bash
# plugin/manage.sh - 插件启停：校验 → 改启用列表 → 重建装配产物

import plugin/registry plugin/deps plugin/validate plugin/assemble

plugin_enable() { # <id>
  local id="$1" problems
  # 先在父 shell 定位：validate 在 $() 子 shell 里跑，它设置的 _PLUGIN_FIRST_PARTY 出不来
  plugin_find "$id" || {
    printf '未知插件：%s\n' "$id" >&2
    return 1
  }
  if [ "$_PLUGIN_FIRST_PARTY" = 1 ]; then
    printf '第一方插件随仓库分发，不单独启用/停用；不想用就把它的键位和 bar 模块从你自己的配置里去掉\n' >&2
    return 1
  fi
  if ! problems="$(plugin_validate "$id")"; then
    printf '%s\n' "$problems" >&2
    return 1
  fi
  plugin_field requires
  plugin_deps_missing "$_PLUGIN_FIELD" || {
    printf '缺依赖：%s\n' "$_PLUGIN_MISSING" >&2
    return 1
  }
  plugin_enabled "$id" && return 0
  plugin_enabled_save "${_PLUGIN_ENABLED_CACHE[@]}" "$id" || return 1
  plugin_assemble || return 1
  _plugin_reload
}

plugin_disable() { # <id>
  local id="$1" one
  plugin_find "$id" || {
    printf '未知插件：%s\n' "$id" >&2
    return 1
  }
  if [ "$_PLUGIN_FIRST_PARTY" = 1 ]; then
    printf '第一方插件随仓库分发，不单独启用/停用\n' >&2
    return 1
  fi
  plugin_enabled "$id" || {
    printf '%s 不在启用列表里\n' "$id" >&2
    return 1
  }
  local -a kept=()
  for one in "${_PLUGIN_ENABLED_CACHE[@]}"; do
    [ "$one" = "$id" ] || kept+=("$one")
  done
  plugin_enabled_save ${kept[@]+"${kept[@]}"} || return 1
  plugin_assemble || return 1
  _plugin_reload
}

plugin_enable_cli() {
  args.init "启用插件：校验 → 写入启用列表 → 重建生成物 → 重载"
  args.add_options "ARG" "id" "插件 id"
  args.process "$@"
  local _args_name
  args.args _args_name
  declare -n pos="$_args_name"
  local id="${pos[0]:-}"
  [ -n "$id" ] || {
    printf '用法: omakase plugin enable <id>\n' >&2
    return 1
  }
  plugin_enable "$id" || return 1
  printf '已启用 %s\n' "$id"
}

plugin_disable_cli() {
  args.init "停用插件：从启用列表移除 → 重建生成物 → 重载"
  args.add_options "ARG" "id" "插件 id"
  args.process "$@"
  local _args_name
  args.args _args_name
  declare -n pos="$_args_name"
  local id="${pos[0]:-}"
  [ -n "$id" ] || {
    printf '用法: omakase plugin disable <id>\n' >&2
    return 1
  }
  plugin_disable "$id" || return 1
  printf '已停用 %s\n' "$id"
}
