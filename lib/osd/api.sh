#!/usr/bin/env bash
# osd/api.sh - 桌面指示条：<0-100> <文本>
# 后端来自配置 osd=dunst|notify-send|none；dunst 在跑时用 dunstify 以便原位替换

import core/args
import core/console

# osd 键的取值范围只在这里列一次，doctor 用它校验
osd_backend_names() {
  printf '%s\n' dunst notify-send none
}

osd() {
  local value="$1" text="$2" backend timeout
  backend="$(omakase_conf osd dunst)"
  timeout="$(omakase_conf osd_timeout_ms 1500)"

  case "$backend" in
    none) return 0 ;;
    notify-send)
      command -v notify-send >/dev/null 2>&1 || return 0
      notify-send -t "$timeout" "$text" -h int:value:"$value"
      ;;
    *)
      if command -v dunstify >/dev/null 2>&1 && pgrep -x dunst >/dev/null 2>&1; then
        dunstify -r 2593 -t "$timeout" "$text" -h int:value:"$value"
      elif command -v notify-send >/dev/null 2>&1; then
        notify-send -t "$timeout" "$text" -h int:value:"$value"
      fi
      ;;
  esac
}

# omakase osd <0-100> <文本>
osd_cli() {
  args.init "桌面指示条"
  args.add_options "ARG" "level" "0-100 的数值"
  args.add_options "ARG" "text" "指示条上的文本"
  args.process "$@"
  # shellcheck disable=SC2155 # nameref 拆两句会变成给目标赋值
  declare -n pos=$(args.args)
  if [ "${#pos[@]}" -lt 2 ] || [[ ! ${pos[0]} =~ ^[0-9]+$ ]] || [ "${pos[0]}" -gt 100 ]; then
    console.stderr "用法: omakase osd <0-100> <文本>"
    return 1
  fi
  osd "${pos[0]}" "${pos[1]}"
}
