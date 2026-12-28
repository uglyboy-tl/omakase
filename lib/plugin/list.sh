#!/usr/bin/env bash
# plugin/list.sh - `omakase plugin list`：全部插件 + 状态
#
# 用 plugin_scan_dirs 取清单（用户目录 + 内置插件目录），字段一次解析。

import plugin/registry

plugin_list_cli() {
  args.init "列出发现的插件与状态"
  args.add_options "EXAMPLE" "" "bundled / enabled / disabled / blocked"
  args.process "$@"

  local id dir fp name requires depends toggle shadow hidden_override st
  while IFS=$'\t' read -r id dir fp _ requires depends _ name _ hidden_override; do
    [ "$name" = "-" ] && name=""
    plugin_state "$id" "$fp" "$requires" "$depends"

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
    if [ "$_PLUGIN_STATE" = blocked ]; then
      if [ -n "$_PLUGIN_MISSING" ]; then
        printf '（缺 %s）' "$_PLUGIN_MISSING"
      elif [ -n "$_PLUGIN_DEPENDS_MISSING" ]; then
        printf '（缺插件 %s）' "$_PLUGIN_DEPENDS_MISSING"
      fi
    fi
    case "${shadow}${hidden_override}" in
      1- | 10) printf '  [覆盖第一方]' ;;
      01) printf '  [用户覆盖未启用]' ;;
    esac
    printf '\n'
  done < <(plugin_scan_dirs)
  return 0
}
