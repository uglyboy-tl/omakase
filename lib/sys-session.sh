#!/usr/bin/env bash
# sys-session.sh - 会话初始化（壁纸 → 熄屏策略 → 开关）；--watch 常驻监听 X 重建后重跑

import core/args config log ui-toggle ui-wallpaper

_session_init() {
  log.write session "start DISPLAY=${DISPLAY:-} XDG_SESSION_TYPE=${XDG_SESSION_TYPE:-未设置}"

  # 1) 壁纸：root pixmap 不持久，登录后要重设。0 成功 / 2 还没选过风格 / 其余失败
  local rc=0 dpms
  wallpaper_refresh || rc=$?
  case "$rc" in
    0) log.write session "壁纸：已按时段重设" ;;
    2) log.write session "壁纸：还没选过风格，跳过" ;;
    *) log.write session "壁纸：重设失败（rc=$rc，原因见 $(log.path wallpaper)）" ;;
  esac

  # 2) 熄屏策略：xset 的状态挂在 X server 上，由配置决定碰不碰
  if [ "$(omakase_conf x_screensaver off)" != leave ]; then
    if xset s off 2> /dev/null; then
      log.write session "已关闭 X 自带屏保"
    else
      log.write session "xset s off 失败"
    fi
  fi
  dpms="$(omakase_conf dpms_off_minutes 30)"
  if [ "$dpms" -gt 0 ] 2> /dev/null; then
    if xset dpms 0 0 $((dpms * 60)) 2> /dev/null; then
      log.write session "DPMS 熄屏设为 ${dpms} 分钟"
    else
      log.write session "xset dpms 失败"
    fi
  else
    log.write session "dpms_off_minutes=0，不改 DPMS"
  fi

  # 3) 开关：各自负责等到需要的窗口（polybar-float 自己等 polybar），这里不掺和服务
  toggle_apply_all settle
  log.write session "done"
}

# 会话重建（注销重登、X 崩溃重启）时 X 的状态全丢，而 omakase-session 是 oneshot +
# RemainAfterExit，不会自己重跑。这里盯 X socket 的 inode：只有 X server 真的重建才变，
# `bspc wm -r` / `i3 restart` 这类只重启窗口管理器的操作不会误触发。
_session_watch() {
  if ! command -v xprop > /dev/null 2>&1; then
    printf 'sys-session --watch: 需要 xprop（x11-utils），退出\n' >&2
    return 1
  fi

  local log_file
  log_file="$(log.path session-watch)"

  # X 的 Unix socket；DISPLAY 可能是 :0 或 :0.0
  _x_socket() {
    local d="${DISPLAY:-}"
    d="${d#*:}"
    printf '/tmp/.X11-unix/X%s' "${d%%.*}"
  }

  # X server 重建后 socket 是新的，inode 随之改变；X 不在时为空
  _x_inode() {
    stat -c %i "$(_x_socket)" 2> /dev/null || true
  }

  # 窗口管理器的标识窗口；WM 还没起来时为空
  _wm_id() {
    xprop -root _NET_SUPPORTING_WM_CHECK 2> /dev/null | grep -o '0x[0-9a-f]\+' | head -n 1
  }

  # 就绪 = X socket 在 + WM 已接管（session 里的 xset / 壁纸都要求这两样）
  _wait_ready() { # <秒>
    local i ticks
    ticks=$(($1 * 5))
    for ((i = 0; i < ticks; i++)); do
      if [ -n "$(_x_inode)" ] && [ -n "$(_wm_id)" ]; then return 0; fi
      sleep 0.2
    done
    return 1
  }

  _restart_session() {
    log.write session-watch "重跑会话初始化"
    if systemctl --user restart omakase-session.service >> "$log_file" 2>&1; then
      log.write session-watch "重跑完成"
    else
      log.write session-watch "重跑失败（见上方输出）"
    fi
  }

  local grace_seconds inode
  grace_seconds=$(($(omakase_conf session_watch_grace_minutes 5) * 60))

  log.write session-watch "watch 启动（pid $$，DISPLAY=${DISPLAY:-未设置}）"
  while :; do
    if ! _wait_ready 60; then
      log.write session-watch "等 X / 窗口管理器超时（60s），重试"
      sleep 2
      continue
    fi
    inode="$(_x_inode)"
    log.write session-watch "已连上 X（socket inode=$inode，wm=$(_wm_id)）"

    # WM 就地重启不影响 X 状态，所以只等 socket inode 变
    while [ -n "$inode" ] && [ "$(_x_inode)" = "$inode" ]; do sleep 5; done
    log.write session-watch "X 重建（inode ${inode} 消失）"

    if ! _wait_ready "$grace_seconds"; then
      log.write session-watch "会话 ${grace_seconds}s 内没有恢复（多半已注销），退出"
      exit 0
    fi
    _restart_session
    sleep 1
  done
}

session_cli() {
  args.init "会话初始化：壁纸 → 熄屏策略 → 开关"
  args.add_options "watch" "w" "常驻：X 重建后重跑初始化（unit 用）"
  args.process "$@"
  args.has "-w" "--watch" && {
    _session_watch
    return
  }
  _session_init
}
