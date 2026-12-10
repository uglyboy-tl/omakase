#!/usr/bin/env bash
# sys-session-watch.sh - 会话重建监视（常驻）：X/WM 重启后重新套用会话初始化

import core/args config log

# `bspc quit` 会重启整个 X 会话，而 omakase-session.service 是 oneshot + RemainAfterExit，
# X 重起后仍算 active、不会重跑，壁纸/DPMS/开关就都停在旧 X 上。所以把 `bspc subscribe` 的连接
# 断开当作「会话重启」信号，等 WM 回来后再跑一次 session。
session_watch_daemon() {
  args.init "会话重建监视（常驻）：X/WM 重启后重新套用会话初始化"
  args.process "$@"

  if ! command -v bspc > /dev/null 2>&1; then
    printf 'session-watch: bspc 未安装，退出\n' >&2
    return 1
  fi

  # 子进程（`omakase sys-session`）的输出也进同一个日志文件
  local log_file
  log_file="$(log.path session-watch)"

  _wait_bspwm() {
    local ticks=$(($1 * 5))
    for _ in $(seq 1 "$ticks"); do
      bspc query -N > /dev/null 2>&1 && return 0
      sleep 0.2
    done
    return 1
  }

  _reapply() {
    log.write session-watch "重新套用会话初始化"
    if omakase sys-session >> "$log_file" 2>&1; then
      log.write session-watch "重新套用完成"
    else
      log.write session-watch "重新套用失败（见上方输出）"
    fi
  }

  local grace_seconds
  grace_seconds=$(($(omakase_conf session_watch_grace_minutes 5) * 60))

  log.write session-watch "watch 启动（pid $$，DISPLAY=${DISPLAY:-未设置}）"
  while :; do
    if ! _wait_bspwm 60; then
      log.write session-watch "等 bspwm 超时（60s），重试"
      sleep 2
      continue
    fi
    log.write session-watch "已连上 bspwm，开始订阅"
    bspc subscribe report > /dev/null 2>&1 || true
    log.write session-watch "bspwm 连接断开（WM 退出或 X 重启）"

    if ! _wait_bspwm "$grace_seconds"; then
      log.write session-watch "会话 ${grace_seconds}s 内没有恢复（多半已注销），退出"
      exit 0
    fi
    _reapply
    sleep 1
  done
}
