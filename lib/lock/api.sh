#!/usr/bin/env bash
# lock/api.sh - 锁屏：「锁定」= 拉起屏保（遮屏、无认证，有输入即退出）
# 将来换 i3lock / swaylock 之类只改 lock_backend。

import core/args

lock_backend() {
  exec "$OMAKASE_HOME/services/screensaver/idle-screensaver.sh" show
}

lock_cli() { # omakase lock
  # 没有选项也没有位置参数：靠 args 的「不接受位置参数」兜住多给的情况
  args.init "立即拉起屏保"
  args.process "$@"
  lock_backend
}
