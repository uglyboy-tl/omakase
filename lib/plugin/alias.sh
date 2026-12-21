#!/usr/bin/env bash
# plugin/alias.sh - 插件 alias 的执行入口（设计见 lib/plugin/DESIGN.md「三」）：
# api 接管（notify / screenshot / volume / brightness / power）与
# 独立命令（`omakase <词>` 找不到内置子命令）都走这里。用户目录优先，再找仓库。

import core/path

# 插件 alias 不许碰的名字：ui-*/sys-* 是框架命名空间，其余是内置子命令。
# ui-about 例外：fastfetch 插件用它替换关于输出。
declare -ga PLUGIN_ALIAS_RESERVED=(menu plugin config 'ui-*' 'sys-*')

plugin_alias_reserved() {
  local pattern
  [ "${1:-}" = ui-about ] && return 1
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

# <命令名>：声明了该 alias 的插件 id（沿用 plugin_scan_dirs 的清单与顺序；缺依赖的不算声明，让系统默认实现生效）
plugin_alias_owner() {
  local want="$1" id dir file line aliases a requires
  import plugin/registry plugin/deps
  while IFS=$'\t' read -r id dir _; do
    file="$dir/plugin.conf"
    [ -r "$file" ] || continue
    aliases=""
    requires=""
    while IFS= read -r line; do
      case "$line" in
        alias=*) aliases+="${line#alias=} " ;;
        requires=*) requires="${line#requires=}" ;;
      esac
    done < "$file"
    for a in $aliases; do
      [ "$a" = "$want" ] || continue
      plugin_deps_missing "$requires" && {
        printf '%s' "$id"
        return 0
      }
      break
    done
  done < <(plugin_scan_dirs)
  return 1
}
