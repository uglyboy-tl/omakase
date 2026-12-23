#!/usr/bin/env bash
# shellcheck disable=SC2034  # 结果变量由 api/notify.sh 等调用方读取
# sys/notify.sh - 系统通知后端：普通通知 + 带数值的指示条（没有 CLI）
# 公开入口 notify 的 CLI 在 api/notify.sh；客户端按 notify_backend 配置或 notify-send → dunstify 探测，都没有则失效。

import config/engine sys/backend_utils

NOTIFY_BACKEND_CANDIDATES=(notify-send dunstify)
_NOTIFY_TIMEOUT_MS=1500

NOTIFY_BACKEND=""
NOTIFY_ERROR=""
_NOTIFY_BACKEND_AUTO_DONE=0
_NOTIFY_BACKEND_AUTO_OK=1
_NOTIFY_BACKEND_AUTO_RESULT=""
_NOTIFY_BACKEND_AUTO_ERR=""

_notify_backend_available() { # <具体后端>
  case "${1:-}" in
    notify-send | dunstify) command -v "$1" > /dev/null 2>&1 ;;
    *) return 1 ;;
  esac
}

_notify_backend_usable() { # <backend>：0 可用 / 1 静态不可用 / 2 无图形会话
  _notify_backend_available "$1" || return 1
  [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || return 2
}

_notify_backend_auto() { # 配置优先；失效时按 notify-send → dunstify 探测，全部不可用则失败
  local configured b configured_candidate="" first=1 rc any_available=0
  if [ "$_NOTIFY_BACKEND_AUTO_DONE" = 1 ]; then
    REPLY="$_NOTIFY_BACKEND_AUTO_RESULT"
    NOTIFY_BACKEND="$REPLY"
    NOTIFY_ERROR="$_NOTIFY_BACKEND_AUTO_ERR"
    return "$_NOTIFY_BACKEND_AUTO_OK"
  fi
  _NOTIFY_BACKEND_AUTO_DONE=1
  NOTIFY_ERROR=""
  omakase_conf_var configured notify_backend auto
  if [ "$configured" != auto ] && sys_backend_is_known "$configured" "${NOTIFY_BACKEND_CANDIDATES[@]}"; then
    configured_candidate="$configured"
  fi
  for b in ${configured_candidate:+"$configured_candidate"} "${NOTIFY_BACKEND_CANDIDATES[@]}"; do
    if [ "$first" = 1 ]; then
      first=0
    elif [ "$b" = "$configured_candidate" ]; then
      continue
    fi
    rc=0
    _notify_backend_usable "$b" || rc=$?
    if [ "$rc" = 0 ]; then
      REPLY="$b"
      NOTIFY_BACKEND="$b"
      _NOTIFY_BACKEND_AUTO_RESULT="$REPLY"
      _NOTIFY_BACKEND_AUTO_OK=0
      _NOTIFY_BACKEND_AUTO_ERR=""
      return 0
    fi
    [ "$rc" = 2 ] && any_available=1
  done
  if [ "$any_available" = 1 ]; then
    NOTIFY_ERROR="通知后端都没法用：有客户端但没有图形会话"
  else
    NOTIFY_ERROR="通知后端都没法用：缺 notify-send/dunstify"
  fi
  NOTIFY_BACKEND=""
  _NOTIFY_BACKEND_AUTO_RESULT=""
  _NOTIFY_BACKEND_AUTO_ERR="$NOTIFY_ERROR"
  _NOTIFY_BACKEND_AUTO_OK=1
  return 1
}

sys_notify_backend_available() {
  NOTIFY_BACKEND=""
  _notify_backend_auto || return 1
  NOTIFY_BACKEND="$REPLY"
}

sys_notify_backend_choices() {
  sys_backend_choices_emit _notify_backend_available "${NOTIFY_BACKEND_CANDIDATES[@]}"
}

sys_notify_backend_resolve() { # <value>：结果写 REPLY
  local value="${1:-auto}"
  sys_backend_resolve_checked notify_backend _notify_backend_available "$value" "${NOTIFY_BACKEND_CANDIDATES[@]}" || return 1
  REPLY="$_SYS_BACKEND_RESOLVED"
}

_notify_backend_doctor() { # <backend>
  local backend="$1" rc=0
  _notify_backend_usable "$backend" || rc=$?
  if [ "$rc" = 0 ]; then
    printf 'check\tok\t通知客户端 %s 可用\t\n' "$backend"
  elif [ "$rc" = 2 ]; then
    printf 'check\tnote\t通知客户端 %s 需要图形会话\t检查 DISPLAY/WAYLAND_DISPLAY\n' "$backend"
  else
    printf 'check\tnote\t通知客户端 %s 不可用\t检查依赖或运行环境\n' "$backend"
  fi
}

sys_notify_backend_doctor() {
  local b
  while IFS= read -r b; do
    [ -n "$b" ] || continue
    _notify_backend_doctor "$b"
  done < <(sys_notify_backend_choices)
  sys_backend_config_doctor notify_backend notify _notify_backend_available "${NOTIFY_BACKEND_CANDIDATES[@]}"
}

sys_notify_backend_send() { # <normal|critical> <标题> [正文...]
  local urgency="$1" tool rc=0
  shift
  NOTIFY_ERROR=""
  case "$urgency" in normal | critical) ;; *)
    NOTIFY_ERROR="未知的通知级别：$urgency"
    return 1
    ;;
  esac
  _notify_backend_auto || return 1
  tool="$NOTIFY_BACKEND"
  "$tool" -u "$urgency" "$@" || rc=$?
  if [ "$rc" != 0 ]; then
    NOTIFY_ERROR="通知发送失败：$tool"
    return 1
  fi
}

sys_notify_backend_osd() { # <0-100> <标题> [正文...]
  local value="$1" tool rc=0
  shift
  NOTIFY_ERROR=""
  [[ $value =~ ^(100|[0-9]{1,2})$ ]] || {
    NOTIFY_ERROR="omakase notify: --osd 的值必须是 0-100 的整数"
    return 1
  }
  _notify_backend_auto || return 1
  tool="$NOTIFY_BACKEND"
  "$tool" -r 2593 -t "$_NOTIFY_TIMEOUT_MS" "$@" -h "int:value:$value" || rc=$?
  if [ "$rc" != 0 ]; then
    NOTIFY_ERROR="通知指示条发送失败：$tool"
    return 1
  fi
}
