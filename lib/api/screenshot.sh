#!/usr/bin/env bash
# api/screenshot.sh - screenshot 的功能包装与 CLI：公开入口保留插件 alias 接管，后端在 sys/screenshot

import core/args
import config/engine
import plugin/alias
import api/notify
import sys/screenshot

screenshot_save_dir() {
  local dir
  omakase_conf_var dir screenshot_dir
  [ -n "$dir" ] || dir="${XDG_PICTURES_DIR:-$HOME/Pictures}/Screenshots"
  printf '%s\n' "$dir"
}

screenshot_run() { # <region|full>
  local mode="$1" dir file
  dir="$(screenshot_save_dir)"
  mkdir -p "$dir" || return 1
  file="$dir/$(date '+%Y-%m-%d_%H%M%S').png"
  if ! sys_screenshot_backend_capture "$mode" "$file"; then
    rm -f "$file"
    notify_error "${SCREENSHOT_ERROR:-截图失败}"
    return 1
  fi
  if [ ! -s "$file" ]; then
    rm -f "$file"
    return 0
  fi
  notify "${SCREENSHOT_NOTE:+$SCREENSHOT_NOTE; }截图已保存: $(basename "$file")"
}

screenshot_cli() {
  plugin_alias_exec screenshot "$@" && return 0
  args.init "截图：full（默认，全屏保存）| region（区域保存，需要配置支持选区的 screenshot_backend）"
  args.add_options "ARG" "模式" "full（默认）| region"
  args.process "$@"
  local _args_name
  args.args _args_name
  declare -n pos="$_args_name"
  case "${pos[0]:-full}" in
    full | region) screenshot_run "${pos[0]:-full}" ;;
    *)
      printf '未知模式：%s（full | region）\n' "${pos[0]}" >&2
      return 1
      ;;
  esac
}
