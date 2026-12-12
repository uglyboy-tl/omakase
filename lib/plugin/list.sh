#!/usr/bin/env bash
# plugin/list.sh - `omakase plugin list`：全部插件 + 状态
#
# 用 plugin_scan_dirs --bad 一次扫完（含坏目录），字段一次解析。

import plugin/common

plugin_list_cli() {
  args.init "列出发现的插件与状态"
  args.add_options "EXAMPLE" "" "bundled / enabled / disabled / blocked"
  args.process "$@"

  local id dir fp bad name toggle shadow st
  while IFS=$'\t' read -r id dir fp bad; do
    # 有声明但没能采纳的目录：不列出来就永远不知道它为何没生效
    if [ -n "$bad" ]; then
      printf '! %s（%s）\n' "$dir" "$bad" >&2
      continue
    fi
    mapfile -t _PLUGIN_LINES 2> /dev/null < "$dir/plugin.conf" || continue

    plugin_state "$id" "$fp"
    plugin_field name
    name="$_PLUGIN_FIELD"

    toggle=""
    if [ -x "$dir/toggle" ]; then
      st=0
      [ -f "$_PLUGIN_STATE_DIR/$id.toggle" ] && read -r st < "$_PLUGIN_STATE_DIR/$id.toggle"
      if [ "$st" = 1 ]; then toggle="开"; else toggle="关"; fi
    fi

    shadow=0
    [ "$fp" = 0 ] && plugin_bundled "$id" && shadow=1

    printf '%-12s %-8s %s' "$id" "$_PLUGIN_STATE" "$name"
    [ -n "$toggle" ] && printf '  [开关 %s]' "$toggle"
    [ "$_PLUGIN_STATE" = blocked ] && printf '（缺 %s）' "$_PLUGIN_MISSING"
    [ "$shadow" = 1 ] && printf '  [覆盖第一方]'
    printf '\n'
  done < <(plugin_scan_dirs --bad)
  return 0
}
