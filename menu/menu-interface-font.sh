#!/usr/bin/env bash
# menu-interface-font.sh - 界面字体页：选一个界面字体（ui_font_family）

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/page.sh"
page_boot "$@"
page_pick 界面字体 omakase ui-font --scope interface
