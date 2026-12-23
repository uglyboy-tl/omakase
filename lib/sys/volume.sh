#!/usr/bin/env bash
# shellcheck disable=SC2034  # 结果变量由 api/volume.sh 与 doctor/config.sh 读取
# sys/volume.sh - 系统音量后端：wpctl → pactl → amixer + 指示条（没有 CLI）
#
# 原作者：Patrick Wicki <patrick.wicki96 at gmail dot com>

import config/engine
import sys/backend_utils

VOLUME_BACKEND_CANDIDATES=(wpctl pactl amixer)

_VOLUME_BACKEND_AUTO_DONE=0
_VOLUME_BACKEND_AUTO_OK=1
_VOLUME_BACKEND_AUTO_RESULT=""
VOLUME_ERROR=""

_volume_backend_available() { # <具体后端>
  command -v "${1:-}" > /dev/null 2>&1
}

# 一次调用同时取音量和静音状态，结果写进 VOLUME_STATE="<0-100> <0|1>"（读不出来就置空）
_volume_backend_state() { # <backend>
  VOLUME_STATE=""
  case "$1" in
    wpctl) VOLUME_STATE="$(wpctl get-volume @DEFAULT_AUDIO_SINK@ 2> /dev/null | awk '$1 == "Volume:" { printf "%d %d\n", int($2 * 100 + 0.5), ($3 == "[MUTED]") }')" ;;
    amixer) VOLUME_STATE="$(amixer sget Master 2> /dev/null | awk -F'[][]' '/%/ { printf "%d %d\n", $2, ($0 ~ /\[off\]/); exit }')" ;;
    pactl)
      # pactl 的音量与静音要分两次查，sink 不存在时都可能读空
      local vol muted=0
      vol="$(pactl get-sink-volume @DEFAULT_SINK@ 2> /dev/null | sed -n 's/.* \([0-9]\+\)%.*/\1/p' | head -n 1)"
      pactl get-sink-mute @DEFAULT_SINK@ 2> /dev/null | grep -q yes && muted=1
      [ -n "$vol" ] && VOLUME_STATE="$vol $muted"
      ;;
  esac
  return 0
}

_volume_backend_usable() { # <backend>：0 可用 / 1 静态不可用 / 2 已装但读不出
  _volume_backend_available "$1" || return 1
  _volume_backend_state "$1"
  [ -n "${VOLUME_STATE%% *}" ] || return 2
}

# 运行时自动选择：同一进程只执行一次；配置优先，失效时按候选顺序找实际可读的后端
_volume_backend_auto() {
  local configured b configured_candidate="" first=1 any_available=0 rc
  if [ "$_VOLUME_BACKEND_AUTO_DONE" = 1 ]; then
    REPLY="$_VOLUME_BACKEND_AUTO_RESULT"
    return "$_VOLUME_BACKEND_AUTO_OK"
  fi
  _VOLUME_BACKEND_AUTO_DONE=1
  VOLUME_ERROR=""
  VOLUME_STATE=""
  omakase_conf_var configured volume_backend auto
  if [ "$configured" != auto ] && sys_backend_is_known "$configured" "${VOLUME_BACKEND_CANDIDATES[@]}"; then
    configured_candidate="$configured"
  fi
  for b in ${configured_candidate:+"$configured_candidate"} "${VOLUME_BACKEND_CANDIDATES[@]}"; do
    if [ "$first" = 1 ]; then
      first=0
    elif [ "$b" = "$configured_candidate" ]; then
      continue
    fi
    rc=0
    _volume_backend_usable "$b" || rc=$?
    if [ "$rc" = 0 ]; then
      REPLY="$b"
      _VOLUME_BACKEND_AUTO_RESULT="$REPLY"
      _VOLUME_BACKEND_AUTO_OK=0
      return 0
    fi
    [ "$rc" = 2 ] && any_available=1
  done
  if [ "$any_available" = 0 ]; then
    VOLUME_ERROR="音量后端都没法用：缺 wpctl/pactl/amixer"
  else
    VOLUME_ERROR="音量后端都没法用：已安装的后端都不可用"
  fi
  _VOLUME_BACKEND_AUTO_RESULT=""
  _VOLUME_BACKEND_AUTO_OK=1
  return 1
}

sys_volume_backend_available() { # 组件级：直接复用 auto 的检测结果
  VOLUME_BACKEND=""
  _volume_backend_auto || return 1
  VOLUME_BACKEND="$REPLY"
}

sys_volume_backend_choices() {
  sys_backend_choices_emit _volume_backend_available "${VOLUME_BACKEND_CANDIDATES[@]}"
}

sys_volume_backend_resolve() { # <value>：结果写 REPLY
  local value="${1:-auto}"
  sys_backend_resolve_checked volume_backend _volume_backend_available "$value" "${VOLUME_BACKEND_CANDIDATES[@]}" || return 1
  REPLY="$_SYS_BACKEND_RESOLVED"
}

_volume_backend_doctor() { # <backend>：单个后端深度探活，输出 check 行
  local backend="$1" percent muted=""
  _volume_backend_state "$backend"
  percent="${VOLUME_STATE%% *}"
  if [ -z "$percent" ]; then
    printf 'check\tnote\t音量后端 %s 已安装但读不出当前音量\t检查音频服务或默认 sink\n' "$backend"
    return 0
  fi
  [ "${VOLUME_STATE##* }" = 1 ] && muted="（已静音）"
  printf 'check\tok\t音量后端 %s 可读：%s%%%s\t\n' "$backend" "$percent" "$muted"
}

sys_volume_backend_doctor() {
  local b
  while IFS= read -r b; do
    [ -n "$b" ] || continue
    _volume_backend_doctor "$b"
  done < <(sys_volume_backend_choices)
  sys_backend_config_doctor volume_backend volume _volume_backend_available "${VOLUME_BACKEND_CANDIDATES[@]}"
}

_volume_backend_unmute() {
  case "$1" in
    wpctl) wpctl set-mute @DEFAULT_AUDIO_SINK@ 0 ;;
    pactl) pactl set-sink-mute @DEFAULT_SINK@ 0 ;;
    amixer) amixer -q sset Master unmute ;;
  esac
}

_volume_backend_step() { # <backend> <up|down> <步进>
  local sign=+
  [ "$2" = down ] && sign=-
  case "$1" in
    wpctl) wpctl set-volume @DEFAULT_AUDIO_SINK@ "$3%$sign" ;;
    pactl) pactl set-sink-volume @DEFAULT_SINK@ "$sign$3%" ;;
    amixer) amixer -q sset Master "$3%$sign" ;;
  esac
}

_volume_backend_toggle_mute() {
  case "$1" in
    wpctl) wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle ;;
    pactl) pactl set-sink-mute @DEFAULT_SINK@ toggle ;;
    amixer) amixer -q sset Master toggle ;;
  esac
}

sys_volume_backend_step() { # <up|down> <step>
  sys_volume_backend_available || return 1
  if ! _volume_backend_unmute "$VOLUME_BACKEND" || ! _volume_backend_step "$VOLUME_BACKEND" "$1" "$2"; then
    VOLUME_ERROR="音量后端 $VOLUME_BACKEND 执行失败"
    return 1
  fi
  _volume_backend_state "$VOLUME_BACKEND"
  if [ -z "${VOLUME_STATE%% *}" ]; then
    VOLUME_ERROR="音量后端 $VOLUME_BACKEND 读不出当前音量"
    return 1
  fi
}

sys_volume_backend_toggle_mute() {
  sys_volume_backend_available || return 1
  if ! _volume_backend_toggle_mute "$VOLUME_BACKEND"; then
    VOLUME_ERROR="音量后端 $VOLUME_BACKEND 执行失败"
    return 1
  fi
  _volume_backend_state "$VOLUME_BACKEND"
  if [ -z "${VOLUME_STATE%% *}" ]; then
    VOLUME_ERROR="音量后端 $VOLUME_BACKEND 读不出当前音量"
    return 1
  fi
}
