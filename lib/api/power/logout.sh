#!/usr/bin/env bash
# logout.sh - 注销（函数库）：logind 优先，没有可用会话时退回「让窗口管理器退出」。
# 多后端扩展点在这里：i3-msg exit / openbox --exit / xfce4-session-logout 等按顺序试。

power_logout() {
  # logind 会走完整个会话清理流程（停 unit、发信号）
  if [ -n "${XDG_SESSION_ID:-}" ] && loginctl terminate-session "$XDG_SESSION_ID" 2> /dev/null; then
    return 0
  fi

  # 没有 logind 会话时退回到结束 WM：bspwm 这类会连带结束 X 会话
  if command -v bspc > /dev/null 2>&1 && bspc quit 2> /dev/null; then
    return 0
  fi

  printf '无法注销：没有可用的 logind 会话，也没有已知的窗口管理器\n' >&2
  return 1
}
