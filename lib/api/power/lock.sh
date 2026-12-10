#!/usr/bin/env bash
# lock.sh - 锁屏（函数库）：按后端依次尝试。
# 真正的锁屏要认证，后端候选 i3lock / xsecurelock / slock / xflock4，以后在这里加；
# 现在唯一可用的备选是内置屏保 —— 遮住屏幕、有输入即结束，不做认证。

power_lock() {
  power_screensaver --start
}
