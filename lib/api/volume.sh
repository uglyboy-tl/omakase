#!/usr/bin/env bash
# api/volume.sh - 音量：后端自适应（wpctl → pactl → amixer）+ 指示条
#
# 原作者：Patrick Wicki <patrick.wicki96 at gmail dot com>

import core/args config api/notify plugin/alias requires

VOLUME_ICON="󰕾"
VOLUME_ICON_MUTE="󰝟"

# 一次调用同时取音量和静音状态，结果写进 VOLUME_STATE="<0-100> <0|1>"（读不出来就置空）
_volume_state() { # <backend>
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
volume_probe() { # 读当前音量并选出可用后端；结果写 VOLUME_BACKEND / VOLUME_STATE
  VOLUME_BACKEND=""
  VOLUME_STATE=""
  requires_check_self || return 1
  local b
  for b in "${REQUIRES_COMMANDS[@]}"; do
    _volume_state "$b"
    [ -n "${VOLUME_STATE%% *}" ] || continue
    VOLUME_BACKEND="$b"
    return 0
  done
  return 1
}

_volume_unmute() {
  case "$1" in
    wpctl) wpctl set-mute @DEFAULT_AUDIO_SINK@ 0 ;;
    pactl) pactl set-sink-mute @DEFAULT_SINK@ 0 ;;
    amixer) amixer -q sset Master unmute ;;
  esac
}

_volume_step() { # <backend> <up|down> <步进>
  local sign=+
  [ "$2" = down ] && sign=-
  case "$1" in
    wpctl) wpctl set-volume @DEFAULT_AUDIO_SINK@ "$3%$sign" ;;
    pactl) pactl set-sink-volume @DEFAULT_SINK@ "$sign$3%" ;;
    amixer) amixer -q sset Master "$3%$sign" ;;
  esac
}

_volume_toggle_mute() {
  case "$1" in
    wpctl) wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle ;;
    pactl) pactl set-sink-mute @DEFAULT_SINK@ toggle ;;
    amixer) amixer -q sset Master toggle ;;
  esac
}

volume_run() { # <up|down|mute>
  local action="$1" step
  omakase_conf_var step volume_step 5
  case "$step" in '' | *[!0-9]*) step=5 ;; esac

  # 连按时避免多个实例交叉执行，否则指示条会来回跳；子 shell 保证退出即释放锁
  (
    exec {fd}<> "${XDG_RUNTIME_DIR:-/tmp}/omakase-volume-$UID.lock"
    flock -x -w 0.1 "$fd" || {
      printf '等待音量锁超时，本次忽略\n' >&2
      exit 1
    }

    local backend percent
    volume_probe || {
      if [ -n "${REQUIRES_MISSING:-}" ]; then
        printf '音量后端都没法用：缺 %s\n' "$REQUIRES_MISSING" >&2
      else
        printf '音量后端都没法用（%s 已装但读不出当前音量）\n' "${REQUIRES_COMMANDS[*]:-没有声明}" >&2
      fi
      exit 1
    }
    backend="$VOLUME_BACKEND"

    case "$action" in
      up | down)
        _volume_unmute "$backend"
        _volume_step "$backend" "$action" "$step"
        ;;
      mute) _volume_toggle_mute "$backend" ;;
    esac

    _volume_state "$backend"
    percent="${VOLUME_STATE%% *}"
    [ -n "$percent" ] || exit 0
    # 指示条的数值是 0-100；后端允许音量超过 100% 时按 100 显示
    [ "$percent" -gt 100 ] && percent=100
    local text="$VOLUME_ICON  ${percent}%"
    [ "${VOLUME_STATE##* }" = 1 ] && text="$VOLUME_ICON_MUTE  已静音"
    notify_osd "$percent" "$text"
  )
}

volume_cli() {
  plugin_alias_exec volume "$@" && return 0
  args.init "音量：up | down | mute"
  args.add_options "ARG" "动作" "up | down | mute"
  args.process "$@"
  local _args_name
  args.args _args_name
  declare -n pos="$_args_name"
  case "${pos[0]:-}" in
    up | down | mute) volume_run "${pos[0]}" ;;
    *)
      printf '未知动作：%s（up | down | mute）\n' "${pos[0]:-（缺）}" >&2
      args.show_help >&2
      return 1
      ;;
  esac
}
