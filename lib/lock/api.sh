#!/usr/bin/env bash
# lock/api.sh - 锁屏：「锁定」= 拉起屏保（遮屏、无认证，有输入即退出）
# 将来换 i3lock / swaylock 之类只改 lock_backend。

[[ -n "${_LOCK_LOADED:-}" ]] && return 0
_LOCK_LOADED=1

lock_backend() {
  exec "$OMAKASE_HOME/services/screensaver/idle-screensaver.sh" show
}

lock_cli() { # omakase lock
  if [ "$#" -gt 0 ]; then
    printf '用法: omakase lock\n' >&2
    return 2
  fi
  lock_backend
}
