#!/usr/bin/env bash
# screensaver.sh - 屏保客户端：先用用户跑着的 xscreensaver，否则按 Chromium 的 D-Bus 名单挨个探。
# 本项目自己的服务独立启动，起来后就是名单里的 freedesktop，客户端不需要知道它。

import core/args

# 名字 对象路径 启动 停止；方法带参数写成「方法,参数」——桌面私有实现只有 SetActive(bool)
_SCREENSAVER_TARGETS="\
org.freedesktop.ScreenSaver /org/freedesktop/ScreenSaver Activate SimulateUserActivity
org.cinnamon.ScreenSaver /org/cinnamon/ScreenSaver SetActive,boolean:true SetActive,boolean:false
org.gnome.ScreenSaver /org/gnome/ScreenSaver Activate Deactivate
org.mate.ScreenSaver /org/mate/ScreenSaver SetActive,boolean:true SetActive,boolean:false
org.xfce.ScreenSaver /org/xfce/ScreenSaver SetActive,boolean:true SetActive,boolean:false"

_ss_call() { # <bus> <path> <方法或「方法,参数」>
  local bus="$1" path="$2" spec="$3" method="${3%%,*}" args=()
  [ "$spec" = "$method" ] || IFS=, read -r -a args <<< "${spec#*,}"
  dbus-send --session --print-reply --dest="$bus" "$path" "$bus.$method" \
    ${args[@]+"${args[@]}"} 2> /dev/null
}

_ss_owned() { # <bus>
  local out
  out="$(_ss_call org.freedesktop.DBus /org/freedesktop/DBus "NameHasOwner,string:$1")" || return 1
  case "$out" in *"boolean true"*) return 0 ;; esac
  return 1
}

# 谁在提供服务：结果写进 SS_PROVIDER（xscreensaver|dbus），DBus 再带 SS_BUS / SS_PATH / SS_START / SS_STOP
_ss_resolve() {
  if pgrep -x xscreensaver > /dev/null 2>&1; then
    SS_PROVIDER=xscreensaver
    return 0
  fi
  command -v dbus-send > /dev/null 2>&1 || return 1
  local bus path start stop
  while read -r bus path start stop; do
    _ss_owned "$bus" || continue
    SS_PROVIDER=dbus SS_BUS="$bus" SS_PATH="$path" SS_START="$start" SS_STOP="$stop"
    return 0
  done <<< "$_SCREENSAVER_TARGETS"
  return 1
}

# xscreensaver 自带计时，我们只发命令
_ss_xscreensaver() { # <start|lock|stop|status>
  command -v xscreensaver-command > /dev/null 2>&1 || {
    printf 'xscreensaver 在跑，但缺 xscreensaver-command\n' >&2
    return 1
  }
  case "$1" in
    start) xscreensaver-command -activate > /dev/null ;;
    lock) xscreensaver-command -lock > /dev/null ;;
    stop) xscreensaver-command -deactivate > /dev/null ;;
    status) xscreensaver-command -time ;;
  esac
}

_ss_dbus() { # <start|lock|stop|status>
  case "$1" in
    start) _ss_call "$SS_BUS" "$SS_PATH" "$SS_START" > /dev/null ;;
    lock) _ss_call "$SS_BUS" "$SS_PATH" Lock > /dev/null ;;
    stop) _ss_call "$SS_BUS" "$SS_PATH" "$SS_STOP" > /dev/null ;;
    status)
      local reply
      reply="$(_ss_call "$SS_BUS" "$SS_PATH" GetActiveTime)" || return 1
      printf '服务 %s，屏保已激活 %s 秒\n' "$SS_BUS" \
        "$(printf '%s\n' "$reply" | sed -n 's/.*uint32 \([0-9]*\).*/\1/p' | grep . || echo '?')"
      ;;
  esac
}

power_screensaver() {
  args.init "屏保：--start | --lock | --stop | --status"
  args.add_options "start" "" "显示屏保"
  args.add_options "lock" "" "锁定"
  args.add_options "stop" "" "收起"
  args.add_options "status" "" "读状态"
  args.add_options "needed" "" "unit 用：系统上还没有屏保服务时返回 0"
  args.process "$@"

  # 「轮到我们了吗」的唯一判据：unit 的 ExecCondition 与服务启动都问这里
  if args.has "--needed"; then
    ! _ss_resolve
    return
  fi

  local action=""
  args.has "--start" && action=start
  args.has "--lock" && action=lock
  args.has "--stop" && action=stop
  args.has "--status" && action=status
  [ -n "$action" ] || {
    args.show_help >&2
    return 1
  }

  _ss_resolve || {
    printf '没有屏保服务（xscreensaver 没在跑，名单里的 D-Bus 名字也都没人占）\n' >&2
    return 1
  }
  "_ss_${SS_PROVIDER}" "$action"
}
