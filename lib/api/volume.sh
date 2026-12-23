#!/usr/bin/env bash
# api/volume.sh - volume 的功能包装与 CLI：公开入口保留插件 alias 接管，后端在 sys/volume

import core/args
import config/engine
import plugin/alias
import sys/notify
import sys/volume

VOLUME_ICON="󰕾"
VOLUME_ICON_MUTE="󰝟"

volume_run() { # <up|down|mute>
  local action="$1" step
  if ! sys_volume_backend_available; then
    printf '%s\n' "${VOLUME_ERROR:-音量后端不可用}" >&2
    return 1
  fi
  omakase_conf_var step volume_step 5
  case "$step" in '' | *[!0-9]*) step=5 ;; esac

  # 连按时避免多个实例交叉执行，否则指示条会来回跳；子 shell 保证退出即释放锁
  (
    exec {fd}<> "${XDG_RUNTIME_DIR:-/tmp}/omakase-volume-$UID.lock"
    flock -x -w 0.1 "$fd" || {
      printf '等待音量锁超时，本次忽略\n' >&2
      exit 1
    }

    local percent
    if ! case "$action" in
      up | down) sys_volume_backend_step "$action" "$step" ;;
      mute) sys_volume_backend_toggle_mute ;;
    esac; then
      printf '%s\n' "${VOLUME_ERROR:-音量后端不可用}" >&2
      exit 1
    fi

    percent="${VOLUME_STATE%% *}"
    [ -n "$percent" ] || exit 0
    # 指示条的数值是 0-100；后端允许音量超过 100% 时按 100 显示
    [ "$percent" -gt 100 ] && percent=100
    local text="$VOLUME_ICON  ${percent}%"
    [ "${VOLUME_STATE##* }" = 1 ] && text="$VOLUME_ICON_MUTE  已静音"
    sys_notify_backend_osd "$percent" "$text" || true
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
