#!/usr/bin/env bash
# notify.sh - 消息输出：图形会话走桌面通知，否则打到命令行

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

notify()       { _notify_impl normal   "$@"; }
notify_error() { _notify_impl critical "$@"; }

# osd - 音量/亮度指示条：<0-100> <图标> <文本>
# 后端来自配置 osd=dunst|notify-send|none；dunst 在跑时用 dunstify 以便原位替换
osd() {
  local value="$1" icon="$2" text="$3"
  local backend timeout
  if ! declare -F omakase_conf >/dev/null 2>&1; then
    source "$(dirname "${BASH_SOURCE[0]}")/config.sh"
  fi
  backend="$(omakase_conf osd dunst)"
  timeout="$(omakase_conf osd_timeout_ms 1500)"

  case "$backend" in
    none) return 0 ;;
    notify-send)
      command -v notify-send >/dev/null 2>&1 || return 0
      notify-send -i "$icon" -t "$timeout" "$text" -h int:value:"$value"
      ;;
    *)
      if command -v dunstify >/dev/null 2>&1 && pgrep -x dunst >/dev/null 2>&1; then
        dunstify -i "$icon" -r 2593 -t "$timeout" "$text" -h int:value:"$value"
      elif command -v notify-send >/dev/null 2>&1; then
        notify-send -i "$icon" -t "$timeout" "$text" -h int:value:"$value"
      fi
      ;;
  esac
}
