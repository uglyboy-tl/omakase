#!/usr/bin/env bash
# menu-about.sh - 「关于」页：插件 alias 可接管；内置系统信息；查看器在 viewer.sh

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/ui.sh"
import plugin/alias
plugin_alias_exec about "$@" || true
source "${BASH_SOURCE[0]%/*}/viewer.sh"
page_boot "$@"

about_output() {
  printf '\033[1m%s\033[0m\n\n' "$(omakase -v)"
  printf '%-8s %s\n' \
    系统 "$(. /etc/os-release && printf %s "$PRETTY_NAME")" \
    内核 "$(uname -r)" \
    主机 "$(hostname)" \
    运行 "$(uptime -p)" \
    会话 "${XDG_SESSION_TYPE:-x11}" \
    桌面 "${XDG_CURRENT_DESKTOP:-?}" \
    终端 "$(command -v ghostty || command -v alacritty || command -v x-terminal-emulator || command -v xterm || echo 无)"
}

show_content --prompt "关于" -- about_output
