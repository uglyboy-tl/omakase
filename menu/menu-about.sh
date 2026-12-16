#!/usr/bin/env bash
# menu-about.sh - 「关于」页：fastfetch 输出，缺失时用内置的系统信息；查看器在 viewer.sh

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/ui.sh"
source "${BASH_SOURCE[0]%/*}/viewer.sh"
page_boot "关于页：系统信息与主题色" "$@"

about_output() {
  if command -v fastfetch > /dev/null 2>&1; then
    fastfetch --pipe false
    return 0
  fi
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

show_content --prompt "关于" --font-size 8 -- about_output
