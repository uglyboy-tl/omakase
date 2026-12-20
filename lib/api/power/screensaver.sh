#!/usr/bin/env bash
# screensaver.sh - 屏保管理层：统一动作（启停 / 锁屏 / 状态 / 抑制 / 屏幕常亮），底下接 xscreensaver 或 D-Bus 名单里的提供方。
# 本项目自己的兜底服务也注册在 org.freedesktop.ScreenSaver 上，是名单里的普通一员。

import core/args

_SS_STAY_AWAKE_STATE=""
_SS_STAY_AWAKE_COOKIE=""
_ss_stay_awake_paths() {
  import core/path
  path.state_dir _SS_STATE_DIR
  _SS_STAY_AWAKE_STATE="$_SS_STATE_DIR/stay-awake"
  _SS_STAY_AWAKE_COOKIE="${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}/omakase-stay-awake.cookie"
}

# 名字 对象路径 启动 停止；方法带参数写成「方法,参数」——各桌面私有实现只有 SetActive(bool)
# freedesktop 两个对象路径都列：KDE 用 /ScreenSaver，我们/Chromium 用 /org/freedesktop/ScreenSaver
_SCREENSAVER_TARGETS="\
org.freedesktop.ScreenSaver /org/freedesktop/ScreenSaver Activate SimulateUserActivity
org.freedesktop.ScreenSaver /ScreenSaver Activate SimulateUserActivity
org.cinnamon.ScreenSaver /org/cinnamon/ScreenSaver SetActive,boolean:true SetActive,boolean:false
org.gnome.ScreenSaver /org/gnome/ScreenSaver SetActive,boolean:true SetActive,boolean:false
org.mate.ScreenSaver /org/mate/ScreenSaver SetActive,boolean:true SetActive,boolean:false
org.xfce.ScreenSaver /org/xfce/ScreenSaver SetActive,boolean:true SetActive,boolean:false"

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

# 谁在提供服务：结果写进 SS_PROVIDER（xscreensaver|dbus），DBus 再带 SS_BUS / SS_PATH / SS_START / SS_STOP
ss_resolve() {
  if pgrep -x xscreensaver > /dev/null 2>&1; then
    SS_PROVIDER=xscreensaver
    return 0
  fi
  command -v dbus-send > /dev/null 2>&1 || return 1
  local bus path start stop
  while read -r bus path start stop; do
    _ss_owned "$bus" || continue
    _ss_path_ok "$bus" "$path" || continue
    SS_PROVIDER=dbus SS_BUS="$bus" SS_PATH="$path" SS_START="$start" SS_STOP="$stop"
    return 0
  done <<< "$_SCREENSAVER_TARGETS"
  return 1
}

_ss_xscreensaver() { # <start|lock|stop|status|inhibit|uninhibit>
  [ "$1" = uninhibit ] && return 0 # 从没抑制成功过
  command -v xscreensaver-command > /dev/null 2>&1 || {
    printf 'xscreensaver 在跑，但缺 xscreensaver-command\n' >&2
    return 1
  }
  case "$1" in
    start) xscreensaver-command -activate > /dev/null ;;
    lock) xscreensaver-command -lock > /dev/null ;;
    stop) xscreensaver-command -deactivate > /dev/null ;;
    status) xscreensaver-command -time ;;
    inhibit)
      printf 'xscreensaver 不支持抑制（没有 throttle 接口）\n' >&2
      return 1
      ;;
    *)
      printf '未知的屏保动作：%s\n' "$1" >&2
      return 1
      ;;
  esac
}

_ss_active_time() { # <GetActiveTime 的回复>
  printf '%s\n' "$1" | sed -n 's/.*uint32 \([0-9]*\).*/\1/p' | grep . || echo '?'
}

_ss_dbus() { # <start|lock|stop|status|inhibit|uninhibit> [cookie]
  case "$1" in
    start) _ss_call "$SS_BUS" "$SS_PATH" "$SS_START" > /dev/null ;;
    lock) _ss_call "$SS_BUS" "$SS_PATH" Lock > /dev/null ;;
    stop) _ss_call "$SS_BUS" "$SS_PATH" "$SS_STOP" > /dev/null ;;
    status)
      local reply
      reply="$(_ss_call "$SS_BUS" "$SS_PATH" GetActive)" || return 1
      case "$reply" in
        *"boolean true"*) ;;
        *)
          printf '服务 %s，未激活\n' "$SS_BUS"
          return 0
          ;;
      esac
      reply="$(_ss_call "$SS_BUS" "$SS_PATH" GetActiveTime)" || return 1
      printf '服务 %s，屏保已激活 %s 秒\n' "$SS_BUS" "$(_ss_active_time "$reply")"
      ;;
    inhibit)
      local reply cookie
      reply="$(_ss_call "$SS_BUS" "$SS_PATH" "Inhibit,string:omakase,string:屏幕常亮")" || {
        printf '屏保服务 %s 不支持抑制（Inhibit）\n' "$SS_BUS" >&2
        return 1
      }
      cookie="$(printf '%s\n' "$reply" | sed -n 's/.*uint32 \([0-9]*\).*/\1/p' | tail -n1)"
      [ -n "$cookie" ] || {
        printf '抑制失败：%s 返回了看不懂的结果\n' "$SS_BUS" >&2
        return 1
      }
      printf '%s\n' "$cookie"
      ;;
    uninhibit)
      case "${2:-}" in
        '' | *[!0-9]*)
          printf '无效的 cookie：%s\n' "${2:-}" >&2
          return 1
          ;;
      esac
      _ss_call "$SS_BUS" "$SS_PATH" "UnInhibit,uint32:$2" > /dev/null
      ;;
    *)
      printf '未知的屏保动作：%s\n' "$1" >&2
      return 1
      ;;
  esac
}

# 按提供方执行动作（不解析参数）：CLI 与 `power suspend` 等内部调用共用
power_screensaver_action() { # <start|lock|stop|status|inhibit|uninhibit> [cookie]
  local action="${1:-}" cookie="${2:-}"
  if ! ss_resolve; then
    # 释放时提供方已经不在了：没有抑制可解，直接算成功
    [ "$action" = uninhibit ] && return 0
    printf '没有屏保服务（xscreensaver 没在跑，名单里的 D-Bus 名字也都没人占）\n' >&2
    return 1
  fi
  "_ss_${SS_PROVIDER}" "$action" ${cookie:+"$cookie"}
}

# 屏幕常亮：状态与 cookie 由核心持有；插件只负责把开关动作转给这里。
# 插件开关的 .toggle 归 plugin toggle 引擎维护；直接调本命令不回写它，下次登录重放仍以开关状态为准。
_ss_stay_awake_release() {
  _ss_stay_awake_paths
  [ -f "$_SS_STAY_AWAKE_COOKIE" ] || return 0
  local cookie=""
  IFS= read -r cookie < "$_SS_STAY_AWAKE_COOKIE" || true
  [ -n "$cookie" ] || {
    rm -f "$_SS_STAY_AWAKE_COOKIE"
    return 0
  }
  # 提供方不在了也就算无抑制可解；其他失败保留 cookie 与错误输出供下次重试
  power_screensaver_action uninhibit "$cookie" || return 1
  rm -f "$_SS_STAY_AWAKE_COOKIE"
}

_ss_stay_awake_acquire() { # [settle] [keep-old]
  local settle="${1:-}" keep_old="${2:-}" tries=1 i out last=""
  [ -n "$settle" ] && tries=15
  _ss_stay_awake_paths
  [ "$keep_old" = 1 ] || _ss_stay_awake_release || return 1
  for ((i = 0; i < tries; i++)); do
    if out="$(power_screensaver_action inhibit 2>&1)" && [ -n "$out" ]; then
      local tmp
      tmp="$(mktemp "${_SS_STAY_AWAKE_COOKIE}.XXXXXX")" || return 1
      if printf '%s\n' "$out" > "$tmp" && mv -f "$tmp" "$_SS_STAY_AWAKE_COOKIE"; then
        return 0
      fi
      rm -f "$tmp"
      return 1
    fi
    last="$out"
    [ "$i" -lt $((tries - 1)) ] && sleep 0.2
  done
  printf '%s\n' "${last:-无法抑制屏保}" >&2
  return 1
}

_ss_stay_awake_set_state() { # <on|off>
  _ss_stay_awake_paths
  if [ "$1" = off ]; then
    rm -f "$_SS_STAY_AWAKE_STATE"
    return 0
  fi
  mkdir -p "${_SS_STAY_AWAKE_STATE%/*}" || return 1
  local tmp
  tmp="$(mktemp "${_SS_STAY_AWAKE_STATE}.XXXXXX")" || return 1
  if printf '1\n' > "$tmp" && mv -f "$tmp" "$_SS_STAY_AWAKE_STATE"; then
    return 0
  fi
  rm -f "$tmp"
  return 1
}

_ss_stay_awake() { # <on|off|restore> [settle]
  local settle="${2:-}"
  case "$1" in
    on)
      _ss_stay_awake_acquire "$settle" || return 1
      if ! _ss_stay_awake_set_state on; then
        _ss_stay_awake_release || true
        return 1
      fi
      ;;
    off)
      _ss_stay_awake_release || return 1
      _ss_stay_awake_set_state off
      ;;
    restore)
      _ss_stay_awake_paths
      # 旧服务进程的 cookie 随进程失效，不能拿去 UnInhibit 新实例（cookie 从 1 重新计数）
      rm -f "$_SS_STAY_AWAKE_COOKIE"
      local desired=""
      [ -f "$_SS_STAY_AWAKE_STATE" ] && IFS= read -r desired < "$_SS_STAY_AWAKE_STATE" || true
      if [ "$desired" = 1 ]; then
        _ss_stay_awake_acquire settle keep-old
      fi
      ;;
    *)
      printf '未知的屏幕常亮动作：%s（可选：on off restore）\n' "$1" >&2
      return 1
      ;;
  esac
}

power_screensaver() {
  args.init "屏保：--start | --lock | --stop | --status | --inhibit | --uninhibit | --stay-awake <on|off|restore>（xscreensaver 或 D-Bus 名单里的提供方）"
  args.add_options "start" "" "显示屏保"
  args.add_options "lock" "" "锁定"
  args.add_options "stop" "" "收起"
  args.add_options "status" "" "读状态"
  args.add_options "inhibit" "" "抑制屏保（打印 cookie）"
  args.add_options "uninhibit" "" "释放 --inhibit 拿到的 cookie" "COOKIE"
  args.add_options "stay-awake" "" "屏幕常亮持久状态：on / off / restore（服务重启后按记录恢复）" "ACTION"
  args.add_options "settle" "" "与 --stay-awake on 合用：重试等待屏保服务就绪"
  args.add_options "needed" "" "unit 用：系统上还没有屏保服务时返回 0"
  args.process "$@"

  # 「轮到我们了吗」的唯一判据：unit 的 ExecCondition 与服务启动都问这里
  if args.has "--needed"; then
    ! ss_resolve
    return
  fi
  if args.has "--stay-awake"; then
    local stay_mode="" stay_settle=""
    args.get.into stay_mode "--stay-awake"
    args.has "--settle" && stay_settle=settle
    _ss_stay_awake "$stay_mode" "$stay_settle"
    return
  fi

  local action="" cookie=""
  args.has "--start" && action=start
  args.has "--lock" && action=lock
  args.has "--stop" && action=stop
  args.has "--status" && action=status
  args.has "--inhibit" && action=inhibit
  if args.has "--uninhibit"; then
    action=uninhibit
    args.get.into cookie "--uninhibit"
  fi
  [ -n "$action" ] || {
    args.show_help >&2
    return 1
  }

  power_screensaver_action "$action" "$cookie"
}
