#!/usr/bin/env bash
# menu-devices.sh - 设备页：无线网络 / 蓝牙 / 音频输出（第一方插件菜单）

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/page.sh"
source "${BASH_SOURCE[0]%/*}/layout.sh"
page_boot "$@"

layout_items_begin
layout_items_add_plugins devices
page_loop "设备" layout_items_print layout_item_run_index
