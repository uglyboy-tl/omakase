#!/usr/bin/env bash
# ui-keys.sh - 快捷键数据：把 sxhkd 实际加载的键位与说明导出成行

import core/args sys-sxhkd plugin/scan plugin/state

SXHKD_CMD="$OMAKASE_HOME/lib/python/sxhkd_shortcuts.py"

# 框架自己的键位说明；插件的键位不写在这里（标签用插件自己的 name）
declare -gA KEYS_LABEL=(
  ["super + semicolon"]="设置菜单"
  ["super + k"]="快捷键一览"
  ["super + Escape"]="重载快捷键"
  ["XF86AudioRaiseVolume"]="音量 +"
  ["XF86AudioLowerVolume"]="音量 -"
  ["XF86AudioMute"]="音量静音"
  ["XF86MonBrightnessUp"]="亮度 +"
  ["XF86MonBrightnessDown"]="亮度 -"
  ["Print"]="截图"
  ["shift + Print"]="截图：全屏"
  ["ctrl + Print"]="截图：仅复制"
  ["ctrl + shift + Print"]="截图：全屏仅复制"
)

declare -gA KEYS_DISPLAY=([super]="Super" [alt]="Alt" [ctrl]="Ctrl" [shift]="Shift" [semicolon]=";" [Print]="PrtSc")

KEYS_SHOW_ALL=0

_keys_prettify() {
  local key="$1" word out=""
  for word in $key; do
    out+="${KEYS_DISPLAY[$word]:-$word} "
  done
  printf '%s' "${out% }"
}

# 插件的键位片段 -> 插件名。conf.d 里是软链，先解析真实路径再比对。
keys_plugin_label() {
  local id target
  target="$(readlink -f "$1" 2> /dev/null)" || return 0
  while IFS= read -r id; do
    [ "$(readlink -f "$(plugin_dir "$id")/bindings.sxhkd" 2> /dev/null)" = "$target" ] && {
      plugin_field "$id" name
      return 0
    }
  done < <(plugin_ids)
  return 0 # 非插件片段：给空标签，别让调用方在 set -e 下被沙死
}

# 键位来源：sxhkd 实际加载的配置 + 第一方插件的静态键位片段（未安装也能列）
_keys_files() {
  sxhkd_conf_files
  # 只列当前可用的插件：未启用的第三方插件挂了键位也会一按就报错
  local id
  while IFS= read -r id; do
    if ! plugin_first_party "$id" && ! plugin_enabled "$id"; then continue; fi
    [ -f "$(plugin_dir "$id")/bindings.sxhkd" ] && printf '%s\n' "$(plugin_dir "$id")/bindings.sxhkd"
  done < <(plugin_ids)
}

# 同一键位取首次出现（即 sxhkd 加载顺序）
keys_rows() {
  local file key cmd plugin_label label
  local -A seen=()
  while IFS= read -r file; do
    plugin_label="$(keys_plugin_label "$file")"
    while IFS=$'\t' read -r key cmd; do
      [ -n "$key" ] || continue
      [ -n "${seen[$key]:-}" ] && continue
      seen["$key"]=1
      label="${KEYS_LABEL[$key]:-${plugin_label:-}}"
      [ -n "$label" ] || [ "$KEYS_SHOW_ALL" = 1 ] || continue
      printf '%s\t%s\t%s\n' "$(_keys_prettify "$key")" "$label" "$cmd"
    done < <("$SXHKD_CMD" "$file")
  done < <(_keys_files)
}

keys_cli() {
  args.init "快捷键数据：一行一个「键位<TAB>描述<TAB>命令」"
  args.add_options "all" "" "列出 sxhkd 加载到的全部键位（含用户自己的）"
  args.process "$@"
  args.has "--all" && KEYS_SHOW_ALL=1
  keys_rows
}
