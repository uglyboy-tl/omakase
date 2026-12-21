#!/usr/bin/env bash
# sys/volume.sh - 系统音量后端：wpctl → pactl → amixer + 指示条（没有 CLI）
#
# 原作者：Patrick Wicki <patrick.wicki96 at gmail dot com>

import config/engine
import sys/protocol

VOLUME_BACKEND_CANDIDATES=(wpctl pactl amixer)

# 一次调用同时取音量和静音状态，结果写进 VOLUME_STATE="<0-100> <0|1>"（读不出来就置空）
volume_state() { # <backend>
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
}

VOLUME_BACKEND=""
_sys_volume_backend_available() { # <具体后端>
  command -v "${1:-}" > /dev/null 2>&1
}

# shellcheck disable=SC2034  # 由 api/volume.sh 的 volume_run 读取
volume_probe() { # 读当前音量并选出可用后端；结果写 VOLUME_BACKEND / VOLUME_STATE
  VOLUME_BACKEND=""
  VOLUME_STATE=""
  REQUIRES_COMMANDS=()
  REQUIRES_MISSING=""
  local configured b
  local -a try=()
  omakase_conf_var configured volume_backend auto
  if ! sys_backend_is_known "$configured" "${VOLUME_BACKEND_CANDIDATES[@]}"; then
    REQUIRES_MISSING="$configured（未知后端）"
    return 1
  fi
  if [ "$configured" != auto ] && _sys_volume_backend_available "$configured"; then
    try+=("$configured")
  else
    for b in "${VOLUME_BACKEND_CANDIDATES[@]}"; do
      _sys_volume_backend_available "$b" || continue
      try+=("$b")
    done
  fi
  for b in "${try[@]}"; do
    REQUIRES_COMMANDS+=("$b")
  done
  if [ "${#try[@]}" -eq 0 ]; then
    if [ "$configured" = auto ]; then
      REQUIRES_MISSING="wpctl/pactl/amixer"
    else
      REQUIRES_MISSING="$configured 不可用，且无可回退后端"
    fi
    return 1
  fi
  for b in "${try[@]}"; do
    volume_state "$b"
    [ -n "${VOLUME_STATE%% *}" ] || continue
    VOLUME_BACKEND="$b"
    return 0
  done
  return 1
}

volume_unmute() {
  case "$1" in
    wpctl) wpctl set-mute @DEFAULT_AUDIO_SINK@ 0 ;;
    pactl) pactl set-sink-mute @DEFAULT_SINK@ 0 ;;
    amixer) amixer -q sset Master unmute ;;
  esac
}

volume_step() { # <backend> <up|down> <步进>
  local sign=+
  [ "$2" = down ] && sign=-
  case "$1" in
    wpctl) wpctl set-volume @DEFAULT_AUDIO_SINK@ "$3%$sign" ;;
    pactl) pactl set-sink-volume @DEFAULT_SINK@ "$sign$3%" ;;
    amixer) amixer -q sset Master "$3%$sign" ;;
  esac
}

volume_toggle_mute() {
  case "$1" in
    wpctl) wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle ;;
    pactl) pactl set-sink-mute @DEFAULT_SINK@ toggle ;;
    amixer) amixer -q sset Master toggle ;;
  esac
}

sys_volume_backend() { # resolve [--choices] [value] | doctor
  case "${1:-}" in
    resolve)
      if [ "${2:-}" = --choices ]; then
        sys_backend_choices_emit _sys_volume_backend_available "${VOLUME_BACKEND_CANDIDATES[@]}"
        return 0
      fi
      sys_backend_resolve_checked volume_backend _sys_volume_backend_available "${2:-auto}" "${VOLUME_BACKEND_CANDIDATES[@]}" || return 1
      printf '%s\n' "$_SYS_BACKEND_RESOLVED"
      ;;
    doctor)
      printf 'dep\tsys/volume\tbad\tcmd:wpctl|pactl|amixer\t音量后端\n'
      sys_backend_doctor_check volume_backend _sys_volume_backend_available "${VOLUME_BACKEND_CANDIDATES[@]}"
      ;;
    *)
      printf 'sys/volume: 未知协议动作：%s\n' "${1:-}" >&2
      return 1
      ;;
  esac
}
