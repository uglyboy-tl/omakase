#!/usr/bin/env bash
# plugin/alias.sh - 子命令注册：插件 alias → omakase 子命令
# 只依赖扫描与 args —— omakase 启动时只需要这一小块，不必拉进状态与装配。

import core/args
import plugin/scan

# 插件 alias 不许覆盖的名字：注册、alias 冲突检查、doctor 提示、omakase --help 的
# NOTICE 都用这份渲染。元素可以带通配（ui-* / sys-*），匹配用 [[ == ]]，所以不要加引号。
declare -ga PLUGIN_ALIAS_RESERVED=(menu plugin config 'ui-*' 'sys-*')

# 插件清单：一行一个「id<TAB>名称<TAB>别名列表」。全部在本进程内拼好：
# 每个字段一次 $( ) 的话，本机每次 fork 约 10ms，7 个插件就要 150ms。
plugin_registry_rows() {
  local id
  while IFS= read -r id; do
    plugin_conf_load "$id" || continue
    printf '%s\t%s\t%s\n' "$id" "${_PLUGIN_KV["$id/name"]:-}" "${_PLUGIN_KV["$id/alias"]:-}"
  done < <(plugin_ids)
}

plugin_alias_reserved() {
  local pattern
  for pattern in "${PLUGIN_ALIAS_RESERVED[@]}"; do
    # shellcheck disable=SC2053 # 本意是模式匹配：ui-* / sys-*
    [[ $1 == $pattern ]] && return 0
  done
  return 1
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
      args.add_subcommand_from plugin/run "$alias" "${label:-插件}（$id）" plugin_dispatch
    done
  done
}

# 插件 alias 的问题清单（doctor 用）：一行一条「<类型>\t<名字>\t<涉及插件>」
#   reserved  撞保留字（插件不会生效）
#   duplicate 两个插件抢同一个 alias（只有前一个生效）
plugin_alias_conflicts() {
  local -A owner=()
  local id label aliases alias
  local -a rows=()
  mapfile -t rows < <(plugin_registry_rows)
  for row in "${rows[@]}"; do
    IFS=$'\t' read -r id label aliases <<< "$row"
    [ -n "$aliases" ] || continue
    for alias in $aliases; do
      if plugin_alias_reserved "$alias"; then
        printf 'reserved\t%s\t%s\n' "$alias" "$id"
        continue
      fi
      if [ -n "${owner[$alias]:-}" ]; then
        printf 'duplicate\t%s\t%s,%s\n' "$alias" "${owner[$alias]}" "$id"
        continue
      fi
      owner["$alias"]="$id"
    done
  done
}
