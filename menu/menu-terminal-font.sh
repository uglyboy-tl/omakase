#!/usr/bin/env bash
# menu-terminal-font.sh - 终端字体页：选一个等宽字体，切换交给 ui-font --scope terminal

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/page.sh"
page_boot "$@"
page_pick 终端字体 omakase ui-font --scope terminal
