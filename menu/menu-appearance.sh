#!/usr/bin/env bash
# menu-appearance.sh - 外观页：主题 / 壁纸 / 界面字体 / 终端字体

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/ui.sh"
source "${BASH_SOURCE[0]%/*}/pages.sh"
page_boot "$@"

menu_items_begin
menu_items_add_group appearance
menu_loop "外观" menu_items_print menu_item_run_index
