#!/usr/bin/env bash
# screensaver.sh - 内置屏保（函数库）：空闲后全屏轮播图片，抑制时同时停 DPMS。
# 入口是 `omakase power screensaver start|stop|status|daemon|dbus`；
# 配置：screensaver_dir / screensaver_idle_seconds / screensaver_slide_seconds。

import core/args config log

# 前置条件不满足就明确失败（unit 用 RestartPreventExitStatus=1，只会失败一次不会反复重启）
_unsupported() {
  log.write screensaver "$1"
  printf 'screensaver: %s\n' "$1" >&2
  exit 1
}

# 读配置 + 前置检查：只在真的要用屏保时才做（`omakase power shutdown` 不该因此失败）
_screensaver_prepare() {
  [ -n "${_SCREENSAVER_READY:-}" ] && return 0

  # 优先级：环境变量 > 配置文件 > 内置默认
  IMAGES="${IDLE_SCREENSAVER_DIR:-$(omakase_conf screensaver_dir)}"
  [ -n "$IMAGES" ] || IMAGES="$(omakase_conf wallpaper_dir)"
  [ -n "$IMAGES" ] || IMAGES="$OMAKASE_HOME/vendor/dynamic-wallpaper/images"
  TIMEOUT="${IDLE_SCREENSAVER_TIMEOUT:-$(omakase_conf screensaver_idle_seconds)}"
  DELAY="${IDLE_SCREENSAVER_DELAY:-$(omakase_conf screensaver_slide_seconds)}"
  STATE="${XDG_RUNTIME_DIR:-/tmp}/idle-screensaver"
  FEH_PID="$STATE/feh.pid"           # 屏保自己启动的 feh，避免误杀用户手动打开的
  INHIBIT_FILE="$STATE/dbus-inhibit" # screensaver-dbus.py 写的心跳文件
  HEARTBEAT_MAX=5                    # 心跳新鲜度上限（秒），超过视为该服务已死

  command -v feh > /dev/null 2>&1 || _unsupported "缺 feh，屏保不可用"
  command -v xprintidle > /dev/null 2>&1 || _unsupported "缺 xprintidle，屏保不可用"
  [ -d "$IMAGES" ] || _unsupported "图源目录不存在：$IMAGES"
  find "$IMAGES" -type f \( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' \) -print -quit 2> /dev/null | grep -q . ||
    _unsupported "图源目录里没有图片：$IMAGES"

  _SCREENSAVER_READY=1
}

# 只认自己启动的 feh：pid 文件 + /proc 校验，避免 PID 复用误判与误杀
feh_pid() {
  [ -s "$FEH_PID" ] || return 1
  local pid
  pid="$(cat "$FEH_PID" 2> /dev/null)" || return 1
  [ -n "$pid" ] && [ "$(cat "/proc/$pid/comm" 2> /dev/null)" = feh ] && printf '%s' "$pid"
}
running() { feh_pid > /dev/null; }

# 只认自己启动的 show：pid 文件 + cmdline 校验，PID 被复用时不至于让「锁定」静默无动作
show_pid() {
  [ -s "$STATE/show.pid" ] || return 1
  local pid cmdline
  pid="$(cat "$STATE/show.pid" 2> /dev/null)" || return 1
  [ -n "$pid" ] || return 1
  cmdline="$(tr '\0' ' ' < "/proc/$pid/cmdline" 2> /dev/null)" || return 1
  [[ $cmdline == *screensaver.sh* ]] || return 1
  printf '%s' "$pid"
}
start_feh() {
  if running; then
    return 0
  fi
  mkdir -p "$STATE"
  feh --fullscreen --auto-zoom --randomize --recursive \
    --hide-pointer --slideshow-delay "$DELAY" "$IMAGES" &
  echo $! > "$FEH_PID"
}
stop_feh() {
  local pid
  pid="$(feh_pid)" || {
    rm -f "$FEH_PID"; return 0
  }
  kill "$pid" 2> /dev/null
  rm -f "$FEH_PID"
}

# 全屏判定走 EWMH：活动窗口的 _NET_WM_STATE 带 FULLSCREEN 就算
_x11_fullscreen() {
  local win
  win="$(xprop -root _NET_ACTIVE_WINDOW 2> /dev/null | grep -o '0x[0-9a-f]\+' | head -n 1)"
  [ -n "$win" ] && [ "$win" != "0x0" ] || return 1
  xprop -id "$win" _NET_WM_STATE 2> /dev/null | grep -q '_NET_WM_STATE_FULLSCREEN'
}

# 每项命中打印一行原因，供 inhibited 与 status 共用
inhibit_reasons() {
  if [ -e "$INHIBIT_FILE" ] &&
    [ "$(($(date +%s) - $(stat -c %Y "$INHIBIT_FILE" 2> /dev/null || echo 0)))" -lt "$HEARTBEAT_MAX" ]; then
    sed 's/^/D-Bus: /' "$INHIBIT_FILE"
  fi
  _x11_fullscreen && echo "全屏窗口"
  # 音频抑制：pw-dump 输出 JSON，用 python3（本项目已有硬依赖）代替 jq
  command -v pw-dump > /dev/null 2>&1 && command -v python3 > /dev/null 2>&1 &&
    pw-dump 2> /dev/null | python3 -c '
import json, sys
try:
    objs = json.load(sys.stdin)
except Exception:
    sys.exit(1)
playing = any(
    o.get("type") == "PipeWire:Interface:Node"
    and o.get("info", {}).get("state") == "running"
    and o.get("info", {}).get("props", {}).get("media.class") == "Stream/Output/Audio"
    for o in objs
)
sys.exit(0 if playing else 1)' 2> /dev/null &&
    echo "音频播放中"
  return 0
}

inhibited() { [ -n "$(inhibit_reasons)" ]; }

# 抑制期间禁用 DPMS，仅在状态翻转时调用 xset
dpms_disabled=0
dpms_hold() {
  [ "$dpms_disabled" = 1 ] && return 0
  xset -dpms 2> /dev/null && dpms_disabled=1
}
dpms_release() {
  [ "$dpms_disabled" = 0 ] && return 0
  xset +dpms 2> /dev/null && dpms_disabled=0
}

# 先等用户停止操作，再监听新的输入结束（避免启动那一下被当成活动）
# 退出路径（包括被杀、终端关闭）统一走 trap 收尾，不让 feh 变孤儿留在屏上
show() {
  mkdir -p "$STATE"
  if show_pid > /dev/null; then
    return 0 # 已经在显示了，不叠一层
  fi
  rm -f "$STATE/show.pid"
  printf '%s' "$$" > "$STATE/show.pid"
  : > "$STATE/hold"
  trap 'stop_feh; rm -f "$STATE/hold" "$STATE/show.pid"' EXIT INT TERM

  start_feh

  # feh 起不来（无 DISPLAY、feh 异常退出）时不能让「锁定」静默成功：屏幕上什么都没有更糟
  sleep 0.3
  if ! running; then
    printf '屏保启动失败：feh 没能显示图片（检查 DISPLAY 与 screensaver_dir）\n' >&2
    return 1
  fi

  # 起来后先给 1 秒宽限期：鼠标点击菜单那一下不算「要退出」，也不至于把人卡在屏幕外。
  # 宽限用固定时长而不是「等到空闲 ≥1s」：后者在用户连续晃动时永远不会开始监听。
  sleep 1

  local idle
  while running; do # 宽限期之后，任何输入（<300ms 前）就结束
    idle="$(xprintidle 2> /dev/null)" || {
      sleep 0.2; continue
    } # 取数失败当作无输入，别退化成「刚有输入」
    [ "$idle" -lt 300 ] && break
    sleep 0.2
  done
}

daemon() {
  mkdir -p "$STATE"
  while :; do
    if [ -e "$STATE/hold" ]; then
      dpms_release
      sleep 1
      continue
    fi
    # 只在屏保未显示时判抑制，否则 feh 自己的全屏窗口会被算作被抑制
    if ! running && inhibited; then
      dpms_hold
      sleep 2
      continue
    fi
    dpms_release
    if [ "$(($(xprintidle) / 1000))" -ge "$TIMEOUT" ]; then
      start_feh
    else
      stop_feh
    fi
    sleep 2
  done
}

status() {
  local reasons
  reasons="$(inhibit_reasons)"
  if [ -e "$STATE/hold" ]; then
    echo "手动暂停中（show/hold）"
  elif [ -n "$reasons" ]; then
    echo "已抑制：不出屏保、不熄屏"
    printf '%s\n' "$reasons" | sed 's/^/  /'
  else
    echo "未抑制"
  fi
  echo "空闲 $(($(xprintidle) / 1000))s / 阈值 ${TIMEOUT}s，屏保显示中: $(running && echo 是 || echo 否)"
  echo "DPMS: $(xset q 2> /dev/null | awk '/DPMS is/{print $3, $4}')（抑制时 daemon 会临时关闭）"
}

# 退出时别把 DPMS 留在关闭状态
trap 'dpms_release' EXIT
trap 'exit 0' INT TERM

power_screensaver() {
  args.init
  args.add_options "start" "" "立即显示一次（不给参数时的默认动作）"
  args.add_options "stop" "" "结束正在显示的屏保"
  args.add_options "status" "" "打印空闲时间与抑制原因"
  args.add_options "daemon" "" "常驻：空闲到点后轮播（unit 用）"
  args.add_options "dbus" "" "提供 org.freedesktop.ScreenSaver 抑制接口（unit 用）"
  args.process "$@"

  if args.has "--dbus"; then
    exec "$OMAKASE_HOME/lib/api/power/screensaver-dbus.py"
  fi
  if args.has "--daemon"; then
    _screensaver_prepare
    daemon
    return
  fi
  if args.has "--status"; then
    _screensaver_prepare
    status
    return
  fi
  if args.has "--stop"; then
    _screensaver_prepare
    rm -f "$STATE/hold" "$STATE/show.pid"
    stop_feh
    return
  fi
  _screensaver_prepare
  show
}
