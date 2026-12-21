#!/usr/bin/env bash
# api/brightness.sh - brightness 的功能包装与 CLI：公开入口保留插件 alias 接管，后端在 sys/brightness

import core/args
import core/cache
import config/engine
import plugin/alias
import api/notify
import sys/notify
import sys/brightness

BRIGHTNESS_ICON="󰃠"

_brightness_unavailable_msg() {
  if [ -n "${REQUIRES_MISSING:-}" ]; then
    printf '亮度后端都没法用：缺 %s\n' "$REQUIRES_MISSING" >&2
  elif [ -n "${REQUIRES_COMMANDS[*]:-}" ]; then
    printf '亮度后端都没法用（%s 已装但读不出数值）\n' "${REQUIRES_COMMANDS[*]}" >&2
  else
    printf '亮度后端都没法用（requires 没有可用后端）\n' >&2
  fi
}

brightness_run() {
  local dir="$1" backend cur new sign
  brightness_load_config
  brightness_read || {
    brightness_ddc_hint
    _brightness_unavailable_msg
    notify_error "亮度调节不可用：后端读不出当前值"
    return 0 # 键位触发的场景不该让上层报错
  }
  backend="$BRIGHTNESS_BACKEND"
  cur="${BRIGHTNESS_PERCENT:-50}"
  if [ "$dir" = up ]; then
    new=$((cur + BRIGHTNESS_STEP))
    [ "$new" -gt 100 ] && new=100
    sign=+
  else
    new=$((cur - BRIGHTNESS_STEP))
    [ "$new" -lt 0 ] && new=0
    sign=-
  fi
  # ddcutil 的当前值走缓存，先写再异步下发（连按时取到的是最新值）
  [ "$backend" = ddcutil ] && cache.put brightness current "$new"
  sys_notify_osd "$new" "$BRIGHTNESS_ICON  ${new}%"
  [ "$new" -ne "$cur" ] && brightness_step "$backend" "$sign" || true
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
      brightness_read || {
        _brightness_unavailable_msg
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
