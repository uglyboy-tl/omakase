#!/usr/bin/env bash
# picom.sh - 让 picom 安全地重读配置（函数库）
#
# picom 12 在窗口树变更中收到 SIGUSR1（重初始化）会命中 wm_free 里的 `wm_is_consistent(wm)` 断言并退出，
# 必现场景：重载配置期间（如 `bspc wm -r`）polybar/dunst 正在重建。所以重载前先等 picom 自身稳定、
# 窗口清单连续 N 次采样不变才发信号；发完确认进程还活着，死了就重新拉起。

PICOM_MIN_UPTIME="${PICOM_MIN_UPTIME:-2}"
PICOM_QUIET_SAMPLES="${PICOM_QUIET_SAMPLES:-5}"
PICOM_RESTART="${PICOM_RESTART:-1}"

picom_pid() { pgrep -x picom | head -n1; }

# 窗口集用 EWMH 的 _NET_CLIENT_LIST，不依赖具体窗口管理器
_picom_window_fingerprint() {
  local ids
  ids="$(xprop -root _NET_CLIENT_LIST 2> /dev/null | grep -o '0x[0-9a-f]\+' | sort || true)"
  printf '%s' "${ids:-no-x11}"
}

# 0 = 可以发信号
picom_wait_stable() {
  local pid age quiet=0 prev="" cur
  pid="$(picom_pid)" || return 1
  for _ in $(seq 1 50); do
    age="$(ps -o etimes= -p "$pid" 2> /dev/null | tr -d ' ' || true)"
    [ -z "$age" ] && return 1
    if [ "$age" -ge "$PICOM_MIN_UPTIME" ]; then
      cur="$(_picom_window_fingerprint)"
      if [ "$cur" = "$prev" ]; then
        quiet=$((quiet + 1))
        [ "$quiet" -ge "$PICOM_QUIET_SAMPLES" ] && return 0
      else
        quiet=0
        prev="$cur"
      fi
    fi
    sleep 0.1
  done
  return 1
}

# 重新拉起 picom：`picom -b` 自己读 XDG 配置
_picom_restart() {
  [ -n "$(picom_pid || true)" ] && return 0
  (setsid picom -b > /dev/null 2>&1 &)
}

# picom 不在就什么都不做；等不到稳定就不发（宁可不生效，也别打死合成器）
picom_reload() {
  local pid
  pid="$(picom_pid)" || return 0
  picom_wait_stable || return 0
  pkill -USR1 -x picom > /dev/null 2>&1 || return 0
  # 确认没有踩中 wm_is_consistent：reinit 是异步的，等它跑完再看进程在不在
  sleep 0.5
  if [ -z "$(picom_pid)" ] && [ "$PICOM_RESTART" = "1" ]; then
    printf 'picom 在重载时退出了（wm_is_consistent），已重新拉起\n' >&2
    _picom_restart
  fi
}
