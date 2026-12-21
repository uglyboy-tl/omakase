#!/usr/bin/env bash
# menu-about.sh - 「关于」页：内容来自 `omakase ui-about`，展示交给 ui_show

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/page.sh"
page_boot "$@"

ui_show --prompt "关于" -- omakase ui-about
