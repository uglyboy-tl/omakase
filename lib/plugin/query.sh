#!/usr/bin/env bash
# plugin/query.sh - plugin menu / paths：遍历插件目录读字段（定位与扫描在 plugin/common.sh）

import plugin/common

# 一行一个 id<TAB>菜单标签；第一方要无缺依赖，第三方要已启用
plugin_menu_cli() {
  args.init "给菜单用的插件清单：一行一个 id<TAB>菜单标签"
  args.process "$@"
  local id dir fp label requires
  while IFS=$'\t' read -r id dir fp _; do
    mapfile -t _PLUGIN_LINES 2> /dev/null < "$dir/plugin.conf" || continue
    plugin_field menu_label
    label="$_PLUGIN_FIELD"
    [ -n "$label" ] || continue
    if plugin_is_first_party "$id" "$fp"; then
      plugin_field requires
      requires="$_PLUGIN_FIELD"
      plugin_deps_missing "$requires" || continue
    else
      plugin_enabled "$id" || continue
    fi
    printf '%s\t%s\n' "$id" "$label"
  done < <(plugin_scan_dirs)
}

# 只给第一方（第三方键位走 plugin render，setup 不重复链）
plugin_paths_cli() {
  args.init "第一方插件里某个文件的 id 与路径"
  args.add_options "ARG" "文件名" "如 bindings.sxhkd"
  args.process "$@"
  local _args_name
  args.args _args_name
  declare -n pos="$_args_name"
  local name="${pos[0]:-}"
  [ -n "$name" ] || {
    printf '用法: omakase plugin paths <文件名>\n' >&2
    return 1
  }
  local id dir fp
  while IFS=$'\t' read -r id dir fp _; do
    [ -f "$dir/$name" ] || continue
    plugin_is_first_party "$id" "$fp" || continue
    printf '%s\t%s\n' "$id" "$dir/$name"
  done < <(plugin_scan_dirs)
}
