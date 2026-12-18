#!/usr/bin/env bash
# menu-system.sh - 系统页：页组子项 → 插件归属项 → 追加的配置项

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/ui.sh"
source "${BASH_SOURCE[0]%/*}/pages.sh"
page_boot "$@"

menu_items_begin
menu_items_add_plugins system
menu_items_add_config system
menu_items_add_group system
menu_loop "系统" menu_items_print menu_item_run_index
