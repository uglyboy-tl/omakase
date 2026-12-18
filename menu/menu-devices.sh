#!/usr/bin/env bash
# menu-devices.sh - 设备页：无线网络 / 蓝牙 / 音频输出（第一方插件菜单）

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/ui.sh"
source "${BASH_SOURCE[0]%/*}/pages.sh"
page_boot "$@"

menu_items_begin
menu_items_add_plugins devices
menu_loop "设备" menu_items_print menu_item_run_index
