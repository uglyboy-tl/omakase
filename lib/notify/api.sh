#!/usr/bin/env bash
# notify/api.sh - 消息输出：图形会话走桌面通知，否则打到命令行

import core/args
import core/console

_notify_impl() {
  local urgency="$1"
  shift
  local msg="$1" title="${2:-设置}"

  # 有图形会话就发桌面通知，否则打到命令行（SELECTOR_UI 只描述选择界面，不代表会话）
  if [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] && command -v notify-send >/dev/null 2>&1 \
    && notify-send -u "$urgency" "$title" "$msg"; then
    return 0
  fi

  if [ "$urgency" = critical ]; then
    console.stderr "$msg"
  else
    console.stdout "$msg"
  fi
}

# 约定：有两个参数就一定会「送达」——桌面发不出去就打终端，所以永远返回 0；
# 只有语法错误（notify_cli 没拿到文本）才返回 1，调用方不必再 || true。
notify()       { _notify_impl normal   "$@"; }
notify_error() { _notify_impl critical "$@"; }

# omakase notify [-e|--error] <文本>（插件与键位用的入口）
notify_cli() {
  args.init "发一条通知"
  args.add_options "error" "e" "以错误级别发送（critical）"
  args.add_options "ARG" "text" "要发送的文本"
  args.add_options "EXAMPLE" "-e 磁盘快满了" "以错误级别发通知"
  args.process "$@"
  # shellcheck disable=SC2155 # nameref 拆两句会变成给目标赋值
  declare -n pos=$(args.args)
  if [ "${#pos[@]}" -eq 0 ]; then
    console.stderr "omakase notify: 缺少要发送的文本（帮助见 omakase help）"
    return 1
  fi
  args.has "-e" "--error" && notify_error "${pos[*]}" || notify "${pos[*]}"
}
