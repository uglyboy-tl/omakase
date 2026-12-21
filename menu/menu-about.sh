#!/usr/bin/env bash
# menu-about.sh - 「关于」页：内容来自 `omakase ui-about`，查看器在 viewer.sh

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/ui.sh"
source "${BASH_SOURCE[0]%/*}/viewer.sh"
page_boot "$@"

show_content --prompt "关于" -- omakase ui-about
