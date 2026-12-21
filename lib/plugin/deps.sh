#!/usr/bin/env bash
# plugin/deps.sh - 插件依赖组探测 + toggle requires/status 探针

# requires 只应快速返回依赖清单，不做探测/网络/设备查询；超时的当作实现不合规
_PLUGIN_TOGGLE_TIMEOUT="${TOGGLE_REQUIRES_TIMEOUT:-0.1}"
# status 可能查硬件（bluetoothctl/nmcli/xinput），卡住不能拖死 doctor/后台刷新
_PLUGIN_TOGGLE_STATUS_TIMEOUT="${TOGGLE_STATUS_TIMEOUT:-2}"

declare -g _PLUGIN_MISSING="" _PLUGIN_TOGGLE_REQUIRES_OUT="" _PLUGIN_TOGGLE_HAS_STATUS=0

# <依赖组 a|b>：任一命令存在即算满足
_plugin_dep_available() {
  local group="$1" candidate
  local -a candidates=()
  IFS='|' read -r -a candidates <<< "$group"
  for candidate in "${candidates[@]}"; do
    command -v "$candidate" > /dev/null 2>&1 && return 0
  done
  return 1
}

# <requires字符串>（空格分隔的依赖组）：缺失的组写进 _PLUGIN_MISSING，返回 0=齐全
plugin_deps_missing() {
  local group
  local -a groups=()
  _PLUGIN_MISSING=""
  read -r -a groups <<< "$1"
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

# <插件目录>：跑 toggle requires，依赖写 _PLUGIN_TOGGLE_REQUIRES_OUT，返回它的退出码（124 = 超时）
# requires 输出里的 @status 是能力标记：剥离后置 _PLUGIN_TOGGLE_HAS_STATUS=1（表示支持 toggle status）
# 需要在进程替换里并行的调用方（toggle --list、plugin_validate）仍自己内联写
plugin_toggle_requires() {
  local rc=0 raw out="" tok
  _PLUGIN_TOGGLE_HAS_STATUS=0
  raw="$(timeout "$_PLUGIN_TOGGLE_TIMEOUT" "$1/toggle" requires < /dev/null 2> /dev/null)" || rc=$?
  for tok in $raw; do
    case "$tok" in
      @status) _PLUGIN_TOGGLE_HAS_STATUS=1 ;;
      *) out="${out:+$out }$tok" ;;
    esac
  done
  _PLUGIN_TOGGLE_REQUIRES_OUT="$out"
  return "$rc"
}

# <插件目录>：跑 toggle status 真实状态；输出 0|1 并返回 0，否则返回 1（调用方先确认 requires 声明了 @status）
plugin_toggle_status() {
  local out
  [ -x "$1/toggle" ] || return 1
  out="$(timeout "$_PLUGIN_TOGGLE_STATUS_TIMEOUT" "$1/toggle" status < /dev/null 2> /dev/null)" || return 1
  case "$out" in
    0 | 1)
      printf '%s\n' "$out"; return 0
      ;;
  esac
  return 1
}
