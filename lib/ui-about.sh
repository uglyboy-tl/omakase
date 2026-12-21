#!/usr/bin/env bash
# ui-about.sh - 「关于」命令：输出终端系统信息；插件 alias 可接管 `omakase ui-about`

import core/args
import plugin/alias
import version

about_output() {
  local version
  version="$(version_read)"
  printf '\033[1momakase %s\033[0m\n\n' "$version"
  printf '%-8s %s\n' \
    系统 "$(. /etc/os-release && printf %s "$PRETTY_NAME")" \
    内核 "$(uname -r)" \
    主机 "$(hostname)" \
    运行 "$(uptime -p)" \
    会话 "${XDG_SESSION_TYPE:-x11}" \
    桌面 "${XDG_CURRENT_DESKTOP:-?}" \
    终端 "$(command -v ghostty || command -v alacritty || command -v x-terminal-emulator || command -v xterm || echo 无)"
}

about_cli() {
  plugin_alias_exec ui-about "$@" && return 0
  args.init "关于本机：输出终端系统信息"
  args.process "$@"
  about_output
}
