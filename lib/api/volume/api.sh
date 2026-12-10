#!/usr/bin/env bash
# api/volume/api.sh - 音量：后端自适应（wpctl → pactl → amixer）+ 指示条
#
# 原作者：Patrick Wicki <patrick.wicki96 at gmail dot com>

import core/args config api/osd/api

VOLUME_ICON="󰕾"
VOLUME_ICON_MUTE="󰝟"
VOLUME_LOCKFILE="${XDG_RUNTIME_DIR:-/tmp}/omakase-volume-$(id -u).lock"

_volume_get() {
  case "$1" in
    wpctl) wpctl get-volume @DEFAULT_AUDIO_SINK@ 2> /dev/null | awk '{print int($2 * 100)}' ;;
    pactl) pactl get-sink-volume @DEFAULT_SINK@ 2> /dev/null | grep -o '[0-9]\+%' | head -n1 | tr -d '%' ;;
    amixer) amixer sget Master 2> /dev/null | awk -F'[][]' '/%/ {print $2; exit}' | tr -d '%' ;;
  esac
}

_volume_muted() {
  case "$1" in
    wpctl) wpctl get-volume @DEFAULT_AUDIO_SINK@ 2> /dev/null | grep -q 'MUTED' ;;
    pactl) pactl get-sink-mute @DEFAULT_SINK@ 2> /dev/null | grep -q 'yes' ;;
    amixer) amixer sget Master 2> /dev/null | grep -q '\[off\]' ;;
  esac
}

_volume_unmute() {
  case "$1" in
    wpctl) wpctl set-mute @DEFAULT_AUDIO_SINK@ 0 ;;
    pactl) pactl set-sink-mute @DEFAULT_SINK@ 0 ;;
    amixer) amixer -q sset Master unmute ;;
  esac
}

_volume_step() {
  local step="$3"
  case "$1" in
    wpctl) wpctl set-volume @DEFAULT_AUDIO_SINK@ "${step}%$2" ;;
    pactl) pactl set-sink-volume @DEFAULT_SINK@ "$2${step}%" ;;
    amixer) amixer -q sset Master "${step}%$2" ;;
  esac
}

_volume_toggle_mute() {
  case "$1" in
    wpctl) wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle ;;
    pactl) pactl set-sink-mute @DEFAULT_SINK@ toggle ;;
    amixer) amixer -q sset Master toggle ;;
  esac
}

# 探测就是「能不能把当前音量读成整数」（pactl 可能指向不存在的 sink）
volume_detect_backend() {
  local b vol
  for b in wpctl pactl amixer; do
    command -v "$b" > /dev/null 2>&1 || continue
    vol="$(_volume_get "$b")"
    if [ -n "$vol" ] && [ "$vol" -ge 0 ] 2> /dev/null; then
      printf '%s' "$b"
      return 0
    fi
  done
  return 1
}

volume_run() { # <up|down|mute>
  local action="$1" backend percent muted step
  step="$(omakase_conf volume_step 5)"
  case "$step" in '' | *[!0-9]*) step=5 ;; esac

  # 连按时避免多个实例交叉执行，否则指示条会来回跳
  touch "$VOLUME_LOCKFILE"
  exec {fd}<> "$VOLUME_LOCKFILE"
  if ! flock -x -w 0.1 "$fd"; then
    printf '等待音量锁超时，本次忽略\n' >&2
    return 1
  fi

  backend="$(volume_detect_backend)" || {
    printf '音量后端都没法用（wpctl / pactl / amixer 已装但读不出音量）\n' >&2
    return 1
  }

  case "$action" in
    up)
      _volume_unmute "$backend"
      _volume_step "$backend" + "$step"
      ;;
    down)
      _volume_unmute "$backend"
      _volume_step "$backend" - "$step"
      ;;
    mute) _volume_toggle_mute "$backend" ;;
  esac

  percent="$(_volume_get "$backend")"
  muted=0
  _volume_muted "$backend" && muted=1
  [ -n "$percent" ] || return 0
  if [ "$muted" = 1 ]; then
    osd "$percent" "$VOLUME_ICON_MUTE  已静音"
  else
    osd "$percent" "$VOLUME_ICON  ${percent}%"
  fi
}

volume_cli() {
  case "${1:-}" in
    up | u | inc | i) volume_run up ;;
    down | dec | d) volume_run down ;;
    mute | m) volume_run mute ;;
    *)
      printf '用法: omakase volume {up|down|mute}\n' >&2
      return 1
      ;;
  esac
}
