#!/usr/bin/env bash
# plugin/alias.sh - 插件 alias 的执行入口（设计见 lib/plugin/DESIGN.md「三」）：
# api 接管（notify / screenshot / volume / brightness / power / about）与
# 独立命令（`omakase <词>` 找不到内置子命令）都走这里。

declare -g _PLUGIN_ALIAS_OWNER="" _PLUGIN_ALIAS_DIR="" _PLUGIN_ALIAS_BIN=""

# 插件 alias 不许碰的名字：ui-*/sys-* 是框架命名空间，其余是内置子命令。
plugin_alias_reserved() {
  case "$1" in
    menu | plugin | config | doctor | ui-* | sys-*) return 0 ;;
  esac
  return 1
}

# <命令名> [参数...]：有插件声明这个 alias 就交给它执行，否则返回 1。
# 命中后不论插件成败都用 exit 收尾——「插件没跑起来」不该悄悄回退到内置实现。
plugin_alias_exec() {
  local want="$1" owner dir bin
  plugin_alias_reserved "$want" && return 1
  _plugin_alias_lookup "$want" || return 1
  owner="$_PLUGIN_ALIAS_OWNER"
  dir="$_PLUGIN_ALIAS_DIR"
  bin="$_PLUGIN_ALIAS_BIN"
  import plugin/run
  shift
  plugin_exec "$owner" "$dir" "$bin" "$@"
  exit $?
}

# <命令名>：按 plugin_alias_scan 给的候选顺序找第一个已启用且依赖齐全的插件
_plugin_alias_lookup() {
  local want="$1" id dir fp requires depends bin
  _PLUGIN_ALIAS_OWNER=""
  _PLUGIN_ALIAS_DIR=""
  _PLUGIN_ALIAS_BIN=""
  import plugin/registry plugin/deps
  while IFS=$'\t' read -r id dir fp _ requires depends bin _ _; do
    [ -n "$id" ] || continue
    plugin_is_first_party "$id" "$fp" || plugin_enabled "$id" || continue
    plugin_deps_fields_ok "$requires" "$depends" || continue
    _PLUGIN_ALIAS_OWNER="$id"
    _PLUGIN_ALIAS_DIR="$dir"
    _PLUGIN_ALIAS_BIN="$bin"
    return 0
  done < <(plugin_alias_scan "$want")
  return 1
}

# <命令名>：声明了该 alias 且依赖齐全的插件 id（供查询/测试）
plugin_alias_owner() {
  _plugin_alias_lookup "$1" || return 1
  printf '%s' "$_PLUGIN_ALIAS_OWNER"
}
