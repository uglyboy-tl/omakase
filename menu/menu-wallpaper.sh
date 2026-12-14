#!/usr/bin/env bash
# menu-wallpaper.sh - 壁纸页：选一个风格，切换交给 `omakase ui-wallpaper <名>`

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/ui.sh"
page_boot "壁纸页：选一个风格" "$@"
page_pick 壁纸 omakase ui-wallpaper
