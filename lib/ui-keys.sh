#!/usr/bin/env bash
# ui-keys.sh - 快捷键数据：把 sxhkd 实际加载的键位与说明导出成行

import core/args sys-sxhkd plugin/common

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

# 结果写 _KEYS_PRETTY（不 echo，避免每行 fork）
_KEYS_PRETTY=""
_keys_prettify() {
  local key="$1" word out=""
  for word in $key; do
    out+="${KEYS_DISPLAY[$word]:-$word} "
  done
  _KEYS_PRETTY="${out% }"
}

# 键位来源：sxhkd 实际加载的配置（无标签）+ 第一方/已启用插件的静态键位片段（带插件名）
# 输出 file<TAB>label
_keys_files() {
  local f
  while IFS= read -r f; do printf '%s\t\n' "$f"; done < <(sxhkd_conf_files)
  local dir line name
  while IFS=$'\t' read -r _ dir; do
    [ -f "$dir/bindings.sxhkd" ] || continue
    name=""
    while IFS= read -r line; do
      case "$line" in
        name=*)
          name="${line#name=}"
          break
          ;;
      esac
    done < "$dir/plugin.conf"
    printf '%s\t%s\n' "$dir/bindings.sxhkd" "$name"
  done < <(plugin_active_dirs)
}

# 同一键位取首次出现（即 sxhkd 加载顺序）
keys_rows() {
  local file key cmd label
  local -A seen=() file_label=()
  local -a files=()
  while IFS=$'\t' read -r file label; do
    files+=("$file")
    [ -n "$label" ] && file_label["$file"]="$label"
  done < <(_keys_files)
  [ "${#files[@]}" -gt 0 ] || return 0

  while IFS=$'\t' read -r file key cmd; do
    [ -n "$key" ] || continue
    [ -n "${seen[$key]:-}" ] && continue
    seen["$key"]=1
    label="${KEYS_LABEL[$key]:-${file_label[$file]:-}}"
    [ -n "$label" ] || [ "$KEYS_SHOW_ALL" = 1 ] || continue
    _keys_prettify "$key"
    printf '%s\t%s\t%s\n' "$_KEYS_PRETTY" "$label" "$cmd"
  done < <("$SXHKD_CMD" "${files[@]}")
}

keys_cli() {
  args.init "快捷键数据：一行一个「键位<TAB>描述<TAB>命令」"
  args.add_options "all" "" "列出 sxhkd 加载到的全部键位（含用户自己的）"
  args.process "$@"
  args.has "--all" && KEYS_SHOW_ALL=1
  keys_rows
}
