#!/usr/bin/env bash
# picom.sh - 让 picom 安全地重读配置（函数库）
#
# SIGUSR1 是 picom 的「重初始化」：不重启进程、无重绘闪烁，是改配置后最省的重载方式。
# 但它有个硬前提：重初始化时窗口树不能在变更中。picom 12 在窗口刚销毁的瞬间 reinit 会命中
# wm_free 里的 `wm_is_consistent(wm)` 断言并直接退出，合成器随之消失（没有透明/阴影/圆角）。
# 必现场景：`bspc wm -r` 期间 polybar/dunst 正在重建，而开关恰好这时发信号。
#
# 因此重载只走 picom_reload：等 picom 自身稳定、窗口清单连续 N 次采样不变才发信号；
# 发完确认进程还活着，死了就重新拉起（配置已落盘，拉起即新状态）。
# 可调：PICOM_MIN_UPTIME（秒，2）、PICOM_QUIET_SAMPLES（5）、PICOM_RESTART（1）。

[[ -n "${_PICOM_LIB_LOADED:-}" ]] && return 0
_PICOM_LIB_LOADED=1

PICOM_MIN_UPTIME="${PICOM_MIN_UPTIME:-2}"
PICOM_QUIET_SAMPLES="${PICOM_QUIET_SAMPLES:-5}"
PICOM_RESTART="${PICOM_RESTART:-1}"

picom_pid() { pgrep -x picom | head -n1; }

# 窗口清单指纹：映射/销毁/重建都会让它变化；没有 bspwm 时退化成固定串
_picom_window_fingerprint() {
  local ids
  ids="$(bspc query -N 2>/dev/null | sort || true)"
  printf '%s' "${ids:-no-bspwm}"
}

# 0 = 可以安全发信号；1 = picom 不在、进程中途消失，或 5 秒内没等到稳定
picom_wait_stable() {
  local pid age quiet=0 prev="" cur
  pid="$(picom_pid)" || return 1
  for _ in $(seq 1 50); do
    age="$(ps -o etimes= -p "$pid" 2>/dev/null | tr -d ' ' || true)"
    [ -z "$age" ] && return 1 # 进程没了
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

# 重新拉起 picom：`picom -b` 自己读 XDG 配置。
_picom_restart() {
  [ -n "$(picom_pid || true)" ] && return 0
  (setsid picom -b >/dev/null 2>&1 &)
}

# 重读配置：picom 不在就什么都不做；等不到稳定就**不发**（宁可不生效，也别打死合成器）
picom_reload() {
  local pid
  pid="$(picom_pid)" || return 0
  picom_wait_stable || return 0
  pkill -USR1 -x picom >/dev/null 2>&1 || return 0
  # 确认没有踩中 wm_is_consistent：reinit 是异步的，等它跑完再看进程在不在
  sleep 0.5
  if [ -z "$(picom_pid)" ] && [ "$PICOM_RESTART" = "1" ]; then
    printf 'picom 在重载时退出了（wm_is_consistent），已重新拉起\n' >&2
    _picom_restart
  fi
}
