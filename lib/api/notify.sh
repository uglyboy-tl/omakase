#!/usr/bin/env bash
# api/notify.sh - notify 的 CLI 入口：公开命令保留插件 alias 接管，后端在 sys/notify

import core/args
import core/console
import plugin/alias
import sys/notify

# 约定「一定送达」：桌面发不出去就打终端，所以这两个永远返回 0
notify() { sys_notify_backend_send normal 设置 "$@" || console.stdout "$@"; }
notify_error() { sys_notify_backend_send critical 设置 "$@" || console.stderr "$@"; }

notify_cli() {
  plugin_alias_exec notify "$@" && return 0
  args.init "发一条通知"
  args.add_options "error" "e" "以错误级别发送（critical）"
  args.add_options "osd" "" "带数值的指示条：值 0-100" "VALUE"
  args.add_options "ARG" "text" "要发送的文本"
  args.add_options "EXAMPLE" "-e 磁盘快满了" "以错误级别发通知"
  args.add_options "EXAMPLE" "--osd 30 音量" "带进度条的指示条"
  args.process "$@"
  local _args_name
  args.args _args_name
  declare -n pos="$_args_name"
  if [ "${#pos[@]}" -eq 0 ]; then
    console.stderr "omakase notify: 缺少要发送的文本（帮助见 omakase help）"
    return 1
  fi

  if args.has "--osd"; then
    local osd=""
    args.get.into osd "--osd" || true
    if ! sys_notify_backend_available; then
      console.stderr "${NOTIFY_ERROR:-通知后端不可用}"
      return 1
    fi
    if ! sys_notify_backend_osd "$osd" "${pos[*]}"; then
      console.stderr "${NOTIFY_ERROR:-发送通知失败}"
      return 1
    fi
    return
  fi

  args.has "-e" "--error" && notify_error "${pos[*]}" || notify "${pos[*]}"
}
