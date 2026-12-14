#!/usr/bin/env bash
# menu-terminal-font.sh - 终端字体页：选一个等宽字体，切换交给 `omakase ui-terminal-font <名>`

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/ui.sh"
page_boot "终端字体页：选一个等宽字体" "$@"
page_pick 字体 omakase ui-terminal-font
