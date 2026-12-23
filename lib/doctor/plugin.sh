#!/usr/bin/env bash
# doctor/plugin.sh - doctor 查询用的插件清单读取

import plugin/registry

# 遍历插件，一次读 plugin.conf；每行 id<TAB>dir<TAB>fp<TAB>name<TAB>bin<TAB>requires
doctor_plugin_scan() {
  local id dir fp name bin requires
  while IFS=$'\t' read -r id dir fp _; do
    plugin_fields_load "$dir" || continue
    plugin_field name
    name="$_PLUGIN_FIELD"
    plugin_field bin
    bin="$_PLUGIN_FIELD"
    plugin_field requires
    requires="$_PLUGIN_FIELD"
    # 空列用 - 占位：消费端都是 `IFS=$'\t' read`，连续 TAB 会被当空白折叠导致列错位
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$id" "$dir" "$fp" "${name:--}" "${bin:--}" "${requires:--}"
  done < <(plugin_scan_dirs)
}
