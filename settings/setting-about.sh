#!/usr/bin/env bash
# setting-about.sh - 「关于」：fastfetch 输出，缺失时用内置的系统信息

set -euo pipefail

source "${OMAKASE_HOME:-$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/..}/lib/bootstrap.sh"
source "$OMAKASE_HOME/lib/ui.sh"
source "$OMAKASE_HOME/lib/show.sh"
ui_boot "$@"

ABOUT_FALLBACK='printf "\033[1momakase\033[0m %s\n\n" "$(cat "$OMAKASE_HOME/VERSION" 2>/dev/null)"; printf "%-8s %s\n" 系统 "$(. /etc/os-release && printf %s "$PRETTY_NAME")" 内核 "$(uname -r)" 主机 "$(hostname)" 运行 "$(uptime -p)" 会话 "${XDG_SESSION_TYPE:-x11}" 桌面 "${XDG_CURRENT_DESKTOP:-?}" 终端 "$(command -v ghostty || command -v alacritty || command -v x-terminal-emulator || command -v xterm || echo 无)"'

about_command() {
  if command -v fastfetch >/dev/null 2>&1; then
    printf 'fastfetch --pipe false'
  else
    printf '%s' "$ABOUT_FALLBACK"
  fi
}

show_content "$(about_command)" --prompt "关于"
