#!/usr/bin/env bash
# plugin/alias.sh - 插件 alias 的执行入口（设计见 plugins/DESIGN.md「三」）：
# api 接管（notify / clipboard / screenshot / volume / brightness / power）与
# 独立命令（`omakase <词>` 找不到内置子命令）都走这里。用户目录优先，再找仓库。

import core/path

# 插件 alias 不许碰的名字：ui-*/sys-* 是框架命名空间，其余是内置子命令。
# 元素可以带通配（ui-* / sys-*），匹配用 [[ == ]]。
declare -ga PLUGIN_ALIAS_RESERVED=(menu plugin config 'ui-*' 'sys-*')

plugin_alias_reserved() {
  local pattern
  for pattern in "${PLUGIN_ALIAS_RESERVED[@]}"; do
    # shellcheck disable=SC2053 # 本意是模式匹配：ui-* / sys-*
    [[ $1 == $pattern ]] && return 0
  done
  return 1
}

# <命令名> [参数...]：有插件声明这个 alias 就交给它执行，否则返回 1。
# 命中后不论插件成败都用 exit 收尾——「插件没跑起来」不该悄悄回退到内置实现。
plugin_alias_exec() {
  local want="$1" owner
  plugin_alias_reserved "$want" && return 1
  owner="$(plugin_alias_owner "$want")" || return 1
  import plugin/run
  shift
  plugin_run_cli "$owner" "$@"
  exit $?
}

# <命令名>：声明了该 alias 的插件 id（用户目录优先，再找仓库）
plugin_alias_owner() {
  local want="$1" user_dir repo_dir root dir file line id aliases a
  user_dir="${PLUGINS_USER_DIR:-${OMAKASE_PLUGIN_USER_DIR:-}}"
  if [ -z "$user_dir" ]; then
    path.config_dir > /dev/null
    user_dir="$SCRIPT_CONFIG_DIR/plugins"
  fi
  repo_dir="${PLUGINS_REPO_DIR:-${OMAKASE_PLUGIN_REPO_DIR:-${OMAKASE_HOME:-}/plugins}}"
  for root in "$user_dir" "$repo_dir"; do
    [ -d "$root" ] || continue
    for dir in "$root"/*/; do
      file="${dir}plugin.conf"
      [ -f "$file" ] || continue
      # 先把 id 与 alias 都收完再判：plugin.conf 里两行的先后不能影响结果
      id=""
      aliases=""
      while IFS= read -r line; do
        case "$line" in
          id=*) id="${line#id=}" ;;
          alias=*) aliases+="${line#alias=} " ;;
        esac
      done < "$file"
      [ -n "$id" ] || continue
      for a in $aliases; do
        [ "$a" = "$want" ] && {
          printf '%s' "$id"
          return 0
        }
      done
    done
  done
  return 1
}
