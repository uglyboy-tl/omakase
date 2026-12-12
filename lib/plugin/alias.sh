#!/usr/bin/env bash
# plugin/alias.sh - 子命令注册：插件 alias → omakase 子命令
# 依赖 common 与 args —— omakase 启动时只需要这一小块，不必拉进校验与装配。

import core/args
import plugin/common

# 插件 alias 不许覆盖的名字：注册、alias 冲突检查、doctor 提示都用这份渲染。
# 元素可以带通配（ui-* / sys-*），匹配用 [[ == ]]，所以不要加引号。
declare -ga PLUGIN_ALIAS_RESERVED=(menu plugin config 'ui-*' 'sys-*')

# 插件清单：一行一个「id<TAB>名称<TAB>别名列表」。全部在本进程内拼好：
# 每个字段一次 $( ) 的话，每次 fork 几百微秒，插件多了就明显。
plugin_registry_rows() {
  local id dir line name alias
  while IFS=$'\t' read -r id dir _; do
    name=""
    alias=""
    while IFS= read -r line; do
      case "$line" in
        name=*) name="${line#name=}" ;;
        alias=*) alias="${line#alias=}" ;;
      esac
    done < "$dir/plugin.conf"
    printf '%s\t%s\t%s\n' "$id" "$name" "$alias"
  done < <(plugin_scan_dirs)
}

plugin_alias_reserved() {
  local pattern
  for pattern in "${PLUGIN_ALIAS_RESERVED[@]}"; do
    # shellcheck disable=SC2053 # 本意是模式匹配：ui-* / sys-*
    [[ $1 == $pattern ]] && return 0
  done
  return 1
}

# alias 反查插件 id（用户目录优先由 plugin_scan_dirs 的扫描顺序保证）
plugin_for_alias() {
  local id name aliases a
  while IFS=$'\t' read -r id name aliases; do
    for a in $aliases; do
      [ "$a" = "$1" ] && {
        printf '%s' "$id"
        return 0
      }
    done
  done < <(plugin_registry_rows)
  return 1
}

# 别名子命令的 handler：反查 id 后交给 plugin_run_cli（与 `plugin run <id>` 同一份实现）
plugin_alias_dispatch() {
  import plugin/run
  local name="${_ARGS_CURRENT_SUBCOMMAND:-}" id
  id="$(plugin_for_alias "$name")" || {
    printf 'omakase: 未知插件别名 %s\n' "$name" >&2
    return 1
  }
  plugin_run_cli "$id" "$@"
}

plugin_register_commands() {
  local -A taken=()
  local id label aliases alias row
  local -a rows=()
  mapfile -t rows < <(plugin_registry_rows)

  for row in "${rows[@]}"; do
    IFS=$'\t' read -r id label aliases <<< "$row"
    [ -n "$aliases" ] || continue
    for alias in $aliases; do
      plugin_alias_reserved "$alias" && continue
      [ -n "${taken[$alias]:-}" ] && continue
      taken["$alias"]=1
      args.add_subcommand_from plugin/run "$alias" "${label:-插件}（$id）" plugin_alias_dispatch
    done
  done
}
