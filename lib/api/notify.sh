#!/usr/bin/env bash
# api/notify.sh - 消息输出：普通通知 + 带数值的指示条

import core/args
import core/console
import config plugin/alias

# notify-send 客户端：有图形会话且有命令才发，成功返回 0（SELECTOR_UI 只描述选择界面，不代表会话）
_notify_send() {
  [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || return 1
  command -v notify-send > /dev/null 2>&1 || return 1
  notify-send "$@"
}

# 约定「一定送达」：桌面发不出去就打终端，所以这两个永远返回 0
notify() { _notify_send -u normal 设置 "$@" || console.stdout "$@"; }
notify_error() { _notify_send -u critical 设置 "$@" || console.stderr "$@"; }

# osd 键的取值范围只在这里列一次，doctor 校验与菜单候选都读这里
osd_backend_names() { printf '%s\n' dunst notify-send none; }

# 指示条停留时长：纯观感参数，不是用户配置
OSD_TIMEOUT_MS=1500

# dunstify 客户端：只有指示条用得上（进度条 + 原位替换）；不可用时返回 1，由调用方退回 notify-send
_dunstify_osd() { # <0-100> <文本>
  local cmd=dunstify
  command -v "$cmd" > /dev/null 2>&1 || return 1
  pgrep -x dunst > /dev/null 2>&1 || return 1
  "$cmd" -r 2593 -t "$OSD_TIMEOUT_MS" "$2" -h "int:value:$1"
}

notify_osd() { # <0-100> <文本>；数值非法时报错并返回 1
  local value="$1" text="$2" backend
  [[ $value =~ ^(100|[0-9]{1,2})$ ]] || {
    console.stderr "omakase notify: --osd 的值必须是 0-100 的整数"
    return 1
  }

  omakase_conf_var backend osd dunst
  [ "$backend" = none ] && return 0
  # 能走 dunstify 就走（发完即返回），走不了统一落 notify-send；指示条发不出去不算错
  [ "$backend" != notify-send ] && _dunstify_osd "$value" "$text" && return 0
  _notify_send -t "$OSD_TIMEOUT_MS" "$text" -h "int:value:$value" || true
}

notify_cli() {
  plugin_alias_exec notify "$@" && return 0
  args.init "发一条通知"
  args.add_options "choices" "" "列出 osd 的可选后端（一行一个）"
  args.add_options "error" "e" "以错误级别发送（critical）"
  args.add_options "osd" "" "带数值的指示条：值 0-100" "VALUE"
  args.add_options "ARG" "text" "要发送的文本"
  args.add_options "EXAMPLE" "-e 磁盘快满了" "以错误级别发通知"
  args.add_options "EXAMPLE" "--osd 30 音量" "带进度条的指示条"
  args.process "$@"
  local _args_name
  args.args _args_name
  declare -n pos="$_args_name"
  if args.has "--choices"; then
    osd_backend_names
    return 0
  fi
  if [ "${#pos[@]}" -eq 0 ]; then
    console.stderr "omakase notify: 缺少要发送的文本（帮助见 omakase help）"
    return 1
  fi

  if args.has "--osd"; then
    local osd=""
    args.get.into osd "--osd" || true
    notify_osd "$osd" "${pos[*]}"
    return
  fi

  args.has "-e" "--error" && notify_error "${pos[*]}" || notify "${pos[*]}"
}
