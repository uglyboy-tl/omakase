#!/usr/bin/env bash
# shellcheck disable=SC2034  # POLYBAR_ERROR 由调用方读取
# sys/polybar.sh - polybar 运行态探测与重载（纯能力，无 CLI）

POLYBAR_ERROR=""

sys_polybar_available() {
  POLYBAR_ERROR=""
  command -v polybar-msg > /dev/null 2>&1 || {
    POLYBAR_ERROR="缺少 polybar-msg（polybar）"
    return 1
  }
}

sys_polybar_doctor() {
  if ! sys_polybar_available; then
    printf 'check\tnote\t%s\t安装 polybar 或忽略\n' "$POLYBAR_ERROR"
    return 0
  fi
  if pgrep -x polybar > /dev/null 2>&1; then
    printf 'check\tok\tpolybar 正在运行\t\n'
  else
    printf 'check\tnote\tpolybar 未在运行\t启动 polybar 或重跑 omakase-setup\n'
  fi
}

sys_polybar_reload() {
  POLYBAR_ERROR=""
  sys_polybar_available || return 1
  pgrep -x polybar > /dev/null 2>&1 || return 0
  polybar-msg cmd restart > /dev/null 2>&1 || {
    POLYBAR_ERROR="polybar 重载失败"
    return 1
  }
}
