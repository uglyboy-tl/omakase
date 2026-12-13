#!/usr/bin/env bash
# doctor/plugin.sh - doctor 专用的插件检查：坏目录 / alias 冲突 / 装配接线 / 开关
#
# 这些只有 doctor 用，所以不放在 lib/plugin/ 里；公共能力从 common 与 alias 取。

import plugin/common plugin/alias

# 遍历插件，一次读 plugin.conf；每行 id<TAB>dir<TAB>fp<TAB>name<TAB>bin<TAB>requires
doctor_plugin_scan() {
  local id dir fp name bin requires
  while IFS=$'\t' read -r id dir fp _; do
    mapfile -t _PLUGIN_LINES 2> /dev/null < "$dir/plugin.conf" || continue
    plugin_field name
    name="$_PLUGIN_FIELD"
    plugin_field bin
    bin="$_PLUGIN_FIELD"
    plugin_field requires
    requires="$_PLUGIN_FIELD"
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$id" "$dir" "$fp" "$name" "$bin" "$requires"
  done < <(plugin_scan_dirs)
}

# <id> <fp> <requires>：blocked 优先，然后 bundled / enabled / disabled
doctor_plugin_state() {
  plugin_state "$1" "$2" "$3"
  printf '%s' "$_PLUGIN_STATE"
}

# 已启用的第三方 id（render 产物的范围）
doctor_plugin_merged_ids() {
  local id dir
  while IFS=$'\t' read -r id dir; do
    printf '%s\n' "$id"
  done < <(plugin_merged_dirs)
}

# 启用列表里的 id（一行一个）：先触发 common 的缓存，再原样输出
doctor_plugin_enabled_ids() {
  plugin_enabled "" || true
  [ "${#_PLUGIN_ENABLED_CACHE[@]}" -gt 0 ] && printf '%s\n' "${_PLUGIN_ENABLED_CACHE[@]}"
  return 0
}

# 坏目录（id 缺失/非法）：一行一个「目录（原因）」
doctor_plugin_bad_dirs() {
  local id dir reason
  while IFS=$'\t' read -r id dir _ reason; do
    [ -n "$reason" ] && printf '%s（%s）\n' "$dir" "$reason"
  done < <(plugin_scan_dirs --bad)
}

# 插件清单：一行一个「id<TAB>名称<TAB>别名列表」。全部在本进程内拼好：
# 每个字段一次 $( ) 的话，每次 fork 几百微秒，插件多了就明显。
doctor_plugin_registry_rows() {
  local id dir line name alias
  while IFS=$'\t' read -r id dir _; do
    name=""
    alias=""
    while IFS= read -r line; do
      case "$line" in
        name=*) name="${line#name=}" ;;
        alias=*) alias="${line#alias=}" ;;
      esac
    done < "$dir/plugin.conf"
    printf '%s\t%s\t%s\n' "$id" "$name" "$alias"
  done < <(plugin_scan_dirs)
}

# alias 冲突：kind<TAB>alias<TAB>who
doctor_plugin_alias_conflicts() {
  local -A owner=()
  local id aliases alias
  local -a rows=()
  mapfile -t rows < <(doctor_plugin_registry_rows)
  for row in "${rows[@]}"; do
    IFS=$'\t' read -r id _ aliases <<< "$row"
    [ -n "$aliases" ] || continue
    for alias in $aliases; do
      if plugin_alias_reserved "$alias"; then
        printf 'reserved\t%s\t%s\n' "$alias" "$id"
        continue
      fi
      if [ -n "${owner[$alias]:-}" ]; then
        printf 'duplicate\t%s\t%s,%s\n' "$alias" "${owner[$alias]}" "$id"
        continue
      fi
      owner["$alias"]="$id"
    done
  done
}

# 装配接线：生成物里有没有这个插件的段落
doctor_plugin_wired() { # <id>
  plugin_find "$1" || return 1
  local dir="$_PLUGIN_DIR"
  if [ -f "$dir/polybar.ini" ]; then
    grep -qx "; omakase plugin: $1" "$_PLUGIN_OUT_POLYBAR" 2> /dev/null || return 1
  fi
  if [ -s "$dir/bindings.sxhkd" ]; then
    grep -qx "# omakase plugin: $1" "$_PLUGIN_OUT_SXHKD" 2> /dev/null || return 1
  fi
  return 0
}

# <id>：0 / 1
doctor_plugin_toggle_state() {
  local f="$_PLUGIN_STATE_DIR/$1.toggle" st
  if [ -f "$f" ] && read -r st < "$f" && [ "$st" = 1 ]; then printf '1'; else printf '0'; fi
}

doctor_mark() { if [ "$1" = 1 ]; then printf '开'; else printf '关'; fi; }
