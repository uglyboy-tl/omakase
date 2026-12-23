#!/usr/bin/env bash
# api/brightness.sh - brightness 的功能包装与 CLI：公开入口保留插件 alias 接管，后端在 sys/brightness

import core/args
import config/engine
import plugin/alias
import api/notify
import sys/notify
import sys/brightness

BRIGHTNESS_ICON="󰃠"

brightness_run() {
  local dir="$1" step new
  if ! sys_brightness_backend_available; then
    printf '%s\n' "${BRIGHTNESS_ERROR:-亮度后端不可用}" >&2
    notify_error "亮度调节不可用" 2> /dev/null || true
    return 1
  fi
  omakase_conf_var step brightness_step 5
  case "$step" in '' | *[!0-9]*) step=5 ;; esac
  if ! sys_brightness_backend_step "$dir" "$step"; then
    printf '%s\n' "${BRIGHTNESS_ERROR:-亮度后端不可用}" >&2
    notify_error "亮度调节不可用" 2> /dev/null || true
    return 1
  fi
  new="${BRIGHTNESS_PERCENT:-50}"
  sys_notify_backend_osd "$new" "$BRIGHTNESS_ICON  ${new}%" || true
}

brightness_cli() {
  plugin_alias_exec brightness "$@" && return 0
  args.init "亮度：up | down | get"
  args.add_options "ARG" "动作" "up | down | get"
  args.process "$@"
  local _args_name
  args.args _args_name
  declare -n pos="$_args_name"
  case "${pos[0]:-}" in
    up | down) brightness_run "${pos[0]}" ;;
    get)
      sys_brightness_backend_get || {
        printf '%s\n' "${BRIGHTNESS_ERROR:-亮度后端不可用}" >&2
        return 1
      }
      printf '%s' "$BRIGHTNESS_PERCENT"
      ;;
    '')
      args.show_help >&2
      return 1
      ;;
    *)
      printf '未知动作：%s（up | down | get）\n' "${pos[0]}" >&2
      return 1
      ;;
  esac
}
