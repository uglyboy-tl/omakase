#!/usr/bin/env bash
# plugin/deps.sh - 依赖组探测：requires 字符串按组检查命令是否存在

declare -g _PLUGIN_MISSING=""

# <依赖组 a|b>：任一命令存在即算满足（单命令走快路径，热路径上多数是单命令）
_plugin_dep_available() {
  local group="$1" candidate
  case "$group" in
    *"|"*)
      local -a candidates=()
      IFS='|' read -r -a candidates <<< "$group"
      for candidate in "${candidates[@]}"; do
        command -v "$candidate" > /dev/null 2>&1 && return 0
      done
      return 1
      ;;
  esac
  command -v "$group" > /dev/null 2>&1
}

# <requires字符串>（空格分隔的依赖组）：缺失的组写进 _PLUGIN_MISSING，返回 0=齐全
plugin_deps_missing() {
  local group requires="$1"
  local -a groups=()
  _PLUGIN_MISSING=""
  [ -n "$requires" ] || return 0
  case "$requires" in
    *[[:space:]]*) ;;
    *)
      _plugin_dep_available "$requires" && return 0
      _PLUGIN_MISSING="$requires"
      return 1
      ;;
  esac
  read -r -a groups <<< "$requires"
  for group in "${groups[@]}"; do
    _plugin_dep_available "$group" || _PLUGIN_MISSING="${_PLUGIN_MISSING:+$_PLUGIN_MISSING }$group"
  done
  [ -z "$_PLUGIN_MISSING" ]
}

# <依赖组...>：组内 `a|b` 任一存在即通过
plugin_deps_ok() {
  local dep
  for dep in "$@"; do
    _plugin_dep_available "$dep" || return 1
  done
  return 0
}
