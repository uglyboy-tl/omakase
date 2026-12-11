#!/usr/bin/env bash
# logout.sh - 注销（函数库）：走 org.freedesktop.login1（logind），跨桌面通用。
# terminate-session 停掉整个 session scope：WM、状态栏与本进程一起结束，DM 回到登录界面。

power_logout() {
  loginctl terminate-session "${XDG_SESSION_ID:-}"
}
