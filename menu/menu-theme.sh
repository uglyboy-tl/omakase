#!/usr/bin/env bash
# menu-theme.sh - 主题页：选一个主题，切换交给 `omakase ui-theme <名>`

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/ui.sh"
page_boot "主题页：选一个主题" "$@"
page_pick 主题 omakase ui-theme
