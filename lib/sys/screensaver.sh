#!/usr/bin/env bash
# shellcheck disable=SC2034  # 结果变量由 API / doctor 读取
# sys/screensaver.sh - 屏保服务后端选择与动作（xscreensaver / D-Bus 提供方，纯能力，无 CLI）
# 本项目自己的兜底服务也注册在 org.freedesktop.ScreenSaver 上，是 D-Bus 名单里的普通一员。

import config/engine sys/backend_utils

SCREENSAVER_BACKEND_CANDIDATES=(xscreensaver dbus)

# 名字 对象路径 启动 停止；方法带参数写成「方法,参数」——各桌面私有实现只有 SetActive(bool)
# freedesktop 两个对象路径都列：KDE 用 /ScreenSaver，我们/Chromium 用 /org/freedesktop/ScreenSaver
_SCREENSAVER_TARGETS="\
org.freedesktop.ScreenSaver /org/freedesktop/ScreenSaver Activate SimulateUserActivity
org.freedesktop.ScreenSaver /ScreenSaver Activate SimulateUserActivity
org.cinnamon.ScreenSaver /org/cinnamon/ScreenSaver SetActive,boolean:true SetActive,boolean:false
org.gnome.ScreenSaver /org/gnome/ScreenSaver SetActive,boolean:true SetActive,boolean:false
org.mate.ScreenSaver /org/mate/ScreenSaver SetActive,boolean:true SetActive,boolean:false
org.xfce.ScreenSaver /org/xfce/ScreenSaver SetActive,boolean:true SetActive,boolean:false"

SCREENSAVER_BACKEND=""
SCREENSAVER_ERROR=""
SCREENSAVER_BUS=""
SCREENSAVER_PATH=""
SCREENSAVER_START=""
SCREENSAVER_STOP=""
_SCREENSAVER_FOUND_BUS=""
_SCREENSAVER_FOUND_PATH=""
_SCREENSAVER_FOUND_START=""
_SCREENSAVER_FOUND_STOP=""

_screensaver_backend_available() { # <backend>
  case "${1:-}" in
    xscreensaver) command -v xscreensaver-command > /dev/null 2>&1 ;;
    dbus) command -v dbus-send > /dev/null 2>&1 ;;
    *) return 1 ;;
  esac
}

_ss_call() { # <bus> <path> <方法或「方法,参数」>
  local bus="$1" path="$2" spec="$3" method="${3%%,*}" args=()
  [ "$spec" = "$method" ] || IFS=, read -r -a args <<< "${spec#*,}"
  dbus-send --session --print-reply --reply-timeout=3000 --dest="$bus" "$path" "$bus.$method" \
    ${args[@]+"${args[@]}"} 2> /dev/null
}

_ss_owned() { # <bus>
  local out
  out="$(_ss_call org.freedesktop.DBus /org/freedesktop/DBus "NameHasOwner,string:$1")" || return 1
  case "$out" in *"boolean true"*) return 0 ;; esac
  return 1
}

# 名字被占不代表对象路径对（如 KDE 的 freedesktop 服务在 /ScreenSaver）
_ss_path_ok() { # <bus> <path>
  dbus-send --session --print-reply --reply-timeout=3000 --dest="$1" "$2" \
    org.freedesktop.DBus.Peer.Ping > /dev/null 2>&1
}

_screensaver_backend_usable() { # <backend>：0 可用 / 1 静态不可用 / 2 命令在但当前没有提供服务
  local backend="${1:-}" bus path start stop
  _screensaver_backend_available "$backend" || return 1
  case "$backend" in
    xscreensaver)
      pgrep -x xscreensaver > /dev/null 2>&1 || return 2
      ;;
    dbus)
      while read -r bus path start stop; do
        _ss_owned "$bus" || continue
        _ss_path_ok "$bus" "$path" || continue
        _SCREENSAVER_FOUND_BUS="$bus"
        _SCREENSAVER_FOUND_PATH="$path"
        _SCREENSAVER_FOUND_START="$start"
        _SCREENSAVER_FOUND_STOP="$stop"
        return 0
      done <<< "$_SCREENSAVER_TARGETS"
      return 2
      ;;
    *) return 1 ;;
  esac
}

_screensaver_backend_set_target() { # <backend>
  if [ "$1" = dbus ]; then
    SCREENSAVER_BUS="$_SCREENSAVER_FOUND_BUS"
    SCREENSAVER_PATH="$_SCREENSAVER_FOUND_PATH"
    SCREENSAVER_START="$_SCREENSAVER_FOUND_START"
    SCREENSAVER_STOP="$_SCREENSAVER_FOUND_STOP"
  else
    SCREENSAVER_BUS=""
    SCREENSAVER_PATH=""
    SCREENSAVER_START=""
    SCREENSAVER_STOP=""
  fi
}

_screensaver_backend_auto() {
  local configured b configured_candidate="" first=1 rc any_available=0
  SCREENSAVER_ERROR=""
  omakase_conf_var configured screensaver_backend auto
  if [ "$configured" != auto ] && sys_backend_is_known "$configured" "${SCREENSAVER_BACKEND_CANDIDATES[@]}"; then
    configured_candidate="$configured"
  fi
  for b in ${configured_candidate:+"$configured_candidate"} "${SCREENSAVER_BACKEND_CANDIDATES[@]}"; do
    if [ "$first" = 1 ]; then
      first=0
    elif [ "$b" = "$configured_candidate" ]; then
      continue
    fi
    rc=0
    _screensaver_backend_usable "$b" || rc=$?
    if [ "$rc" = 0 ]; then
      REPLY="$b"
      SCREENSAVER_BACKEND="$b"
      _screensaver_backend_set_target "$b"
      return 0
    fi
    [ "$rc" = 2 ] && any_available=1
  done
  SCREENSAVER_BACKEND=""
  _screensaver_backend_set_target ""
  if [ "$any_available" = 1 ]; then
    SCREENSAVER_ERROR="没有屏保服务（xscreensaver 没在跑，名单里的 D-Bus 名字也都没人占）"
  else
    SCREENSAVER_ERROR="屏保后端都没法用：缺 xscreensaver-command/dbus-send"
  fi
  return 1
}

sys_screensaver_backend_available() {
  SCREENSAVER_BACKEND=""
  _screensaver_backend_auto || return 1
  SCREENSAVER_BACKEND="$REPLY"
}

sys_screensaver_backend_choices() {
  sys_backend_choices_emit _screensaver_backend_available "${SCREENSAVER_BACKEND_CANDIDATES[@]}"
}

sys_screensaver_backend_resolve() { # <value>：结果写 REPLY
  local value="${1:-auto}"
  sys_backend_resolve_checked screensaver_backend _screensaver_backend_available "$value" "${SCREENSAVER_BACKEND_CANDIDATES[@]}" || return 1
  REPLY="$_SYS_BACKEND_RESOLVED"
}

_screensaver_backend_doctor() { # <backend>
  local rc=0
  _screensaver_backend_usable "$1" || rc=$?
  if [ "$rc" = 0 ]; then
    if [ "$1" = xscreensaver ]; then
      printf 'check\tok\t屏保后端 xscreensaver 正在运行\t\n'
    else
      printf 'check\tok\t屏保后端 dbus 可用（%s %s）\t\n' "$_SCREENSAVER_FOUND_BUS" "$_SCREENSAVER_FOUND_PATH"
    fi
  elif [ "$1" = xscreensaver ]; then
    printf 'check\tnote\txscreensaver 未在运行\t启动 xscreensaver 或使用 D-Bus / 兜底服务\n'
  else
    printf 'check\tnote\t没有 D-Bus 屏保服务在运行\t启动桌面屏保服务或 omakase-screensaver.service\n'
  fi
}

sys_screensaver_backend_doctor() {
  local b any=0
  while IFS= read -r b; do
    [ -n "$b" ] || continue
    any=1
    _screensaver_backend_doctor "$b"
  done < <(sys_screensaver_backend_choices)
  [ "$any" = 1 ] ||
    printf 'check\tnote\t缺少屏保客户端命令（xscreensaver-command / dbus-send）\t安装 xscreensaver 或 dbus 工具\n'
  sys_backend_config_doctor screensaver_backend screensaver _screensaver_backend_available "${SCREENSAVER_BACKEND_CANDIDATES[@]}"
}

_screensaver_active_time() { # <GetActiveTime 的回复>
  printf '%s\n' "$1" | sed -n 's/.*uint32 \([0-9]*\).*/\1/p' | grep . || echo '?'
}

_screensaver_xscreensaver_action() { # <start|lock|stop|status|inhibit|uninhibit>
  local action="$1"
  REPLY=""
  case "$action" in
    start) xscreensaver-command -activate > /dev/null || {
      SCREENSAVER_ERROR="屏保后端 xscreensaver 执行失败"; return 1
    } ;;
    lock) xscreensaver-command -lock > /dev/null || {
      SCREENSAVER_ERROR="屏保后端 xscreensaver 执行失败"; return 1
    } ;;
    stop) xscreensaver-command -deactivate > /dev/null || {
      SCREENSAVER_ERROR="屏保后端 xscreensaver 执行失败"; return 1
    } ;;
    status) REPLY="$(xscreensaver-command -time 2>&1)" || {
      SCREENSAVER_ERROR="屏保后端 xscreensaver 执行失败"; return 1
    } ;;
    inhibit)
      SCREENSAVER_ERROR="xscreensaver 不支持抑制（没有 throttle 接口）"
      return 1
      ;;
    uninhibit) return 0 ;;
    *)
      SCREENSAVER_ERROR="未知的屏保动作：$action"
      return 1
      ;;
  esac
}

_screensaver_dbus_action() { # <start|lock|stop|status|inhibit|uninhibit> [cookie]
  local action="$1" cookie="${2:-}" reply
  REPLY=""
  case "$action" in
    start)
      _ss_call "$SCREENSAVER_BUS" "$SCREENSAVER_PATH" "$SCREENSAVER_START" > /dev/null ||
        {
          SCREENSAVER_ERROR="屏保后端 dbus 执行失败"; return 1
        }
      ;;
    lock)
      _ss_call "$SCREENSAVER_BUS" "$SCREENSAVER_PATH" Lock > /dev/null ||
        {
          SCREENSAVER_ERROR="屏保后端 dbus 执行失败"; return 1
        }
      ;;
    stop)
      _ss_call "$SCREENSAVER_BUS" "$SCREENSAVER_PATH" "$SCREENSAVER_STOP" > /dev/null ||
        {
          SCREENSAVER_ERROR="屏保后端 dbus 执行失败"; return 1
        }
      ;;
    status)
      reply="$(_ss_call "$SCREENSAVER_BUS" "$SCREENSAVER_PATH" GetActive)" ||
        {
          SCREENSAVER_ERROR="屏保后端 dbus 执行失败"; return 1
        }
      case "$reply" in
        *"boolean true"*) ;;
        *)
          REPLY="服务 $SCREENSAVER_BUS，未激活"
          return 0
          ;;
      esac
      reply="$(_ss_call "$SCREENSAVER_BUS" "$SCREENSAVER_PATH" GetActiveTime)" ||
        {
          SCREENSAVER_ERROR="屏保后端 dbus 执行失败"; return 1
        }
      REPLY="服务 $SCREENSAVER_BUS，屏保已激活 $(_screensaver_active_time "$reply") 秒"
      ;;
    inhibit)
      reply="$(_ss_call "$SCREENSAVER_BUS" "$SCREENSAVER_PATH" "Inhibit,string:omakase,string:屏幕常亮")" || {
        SCREENSAVER_ERROR="屏保服务 $SCREENSAVER_BUS 不支持抑制（Inhibit）"
        return 1
      }
      cookie="$(printf '%s\n' "$reply" | sed -n 's/.*uint32 \([0-9]*\).*/\1/p' | tail -n1)"
      [ -n "$cookie" ] || {
        SCREENSAVER_ERROR="抑制失败：$SCREENSAVER_BUS 返回了看不懂的结果"
        return 1
      }
      REPLY="$cookie"
      ;;
    uninhibit)
      case "$cookie" in
        '' | *[!0-9]*)
          SCREENSAVER_ERROR="无效的 cookie：$cookie"
          return 1
          ;;
      esac
      _ss_call "$SCREENSAVER_BUS" "$SCREENSAVER_PATH" "UnInhibit,uint32:$cookie" > /dev/null ||
        {
          SCREENSAVER_ERROR="屏保后端 dbus 执行失败"; return 1
        }
      ;;
    *)
      SCREENSAVER_ERROR="未知的屏保动作：$action"
      return 1
      ;;
  esac
}

_screensaver_backend_action() { # <action> [cookie]
  local action="${1:-}" cookie="${2:-}"
  SCREENSAVER_ERROR=""
  REPLY=""
  if ! _screensaver_backend_auto; then
    if [ "$action" = uninhibit ]; then
      SCREENSAVER_ERROR=""
      return 0
    fi
    return 1
  fi
  case "$SCREENSAVER_BACKEND" in
    xscreensaver) _screensaver_xscreensaver_action "$action" ;;
    dbus) _screensaver_dbus_action "$action" "$cookie" ;;
    *) return 1 ;;
  esac
}

sys_screensaver_backend_start() { _screensaver_backend_action start; }
sys_screensaver_backend_lock() { _screensaver_backend_action lock; }
sys_screensaver_backend_stop() { _screensaver_backend_action stop; }
sys_screensaver_backend_status() { _screensaver_backend_action status; }
sys_screensaver_backend_inhibit() { _screensaver_backend_action inhibit; }
sys_screensaver_backend_uninhibit() { _screensaver_backend_action uninhibit "${1:-}"; }
