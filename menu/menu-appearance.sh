#!/usr/bin/env bash
# menu-appearance.sh - 外观页：主题 / 壁纸 / 界面字体 / 终端字体

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/page.sh"
source "${BASH_SOURCE[0]%/*}/layout.sh"
page_boot "$@"

layout_items_begin
layout_items_add_group appearance
page_loop "外观" layout_items_print layout_item_run_index
