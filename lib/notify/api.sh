#!/usr/bin/env bash
# notify/api.sh - 消息输出：图形会话走桌面通知，否则打到命令行

[[ -n "${_NOTIFY_LOADED:-}" ]] && return 0
_NOTIFY_LOADED=1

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
    echo "$msg" >&2
  else
    echo "$msg"
  fi
}

# 约定：有两个参数就一定会「送达」——桌面发不出去就打终端，所以永远返回 0；
# 只有语法错误（notify_cli 没拿到文本）才返回 2，调用方不必再 || true。
notify()       { _notify_impl normal   "$@"; }
notify_error() { _notify_impl critical "$@"; }

# omakase notify [-e|--error] <文本>（插件与键位用的入口）
notify_cli() {
  local level=normal
  case "${1:-}" in
    -e | --error)
      level=critical
      shift
      ;;
  esac
  if [ -z "${1:-}" ]; then
    printf '用法: omakase notify [-e|--error] <文本>\n' >&2
    return 2
  fi
  if [ "$level" = critical ]; then
    notify_error "$*"
  else
    notify "$*"
  fi
}
