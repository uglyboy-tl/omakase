#!/usr/bin/env bash
# menu-system.sh - 系统页：页组子项 → 插件归属项 → 追加的配置项

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/page.sh"
source "${BASH_SOURCE[0]%/*}/layout.sh"
page_boot "$@"

layout_items_begin
layout_items_add_plugins system
layout_items_add_group system
page_loop "系统" layout_items_print layout_item_run_index
