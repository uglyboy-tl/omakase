#!/usr/bin/env bash
# menu-wallpaper.sh - 壁纸页：选一个风格，切换交给 `omakase ui-wallpaper <名>`

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/page.sh"
page_boot "$@"
page_pick 壁纸 omakase ui-wallpaper
