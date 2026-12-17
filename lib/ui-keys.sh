#!/usr/bin/env bash
# ui-keys.sh - 快捷键数据：把 sxhkd 实际加载的键位与说明导出成行

import core/args sys-sxhkd plugin/common

KEYS_CMD="$OMAKASE_HOME/lib/python/keys.py"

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
KEYS_ALIGN=0

# 键位来源：sxhkd 实际加载的配置（无标签）+ 第一方/已启用插件的静态键位片段（带插件名）
# 输出 file<TAB>label
_keys_files() {
  local f dir line name
  local -a plugin_files=()
  sxhkd_conf_files > /dev/null
  plugin_active_dirs > /dev/null
  for dir in "${PLUGIN_ACTIVE_DIRS[@]}"; do
    [ -f "$dir/bindings.sxhkd" ] && plugin_files+=("$dir/bindings.sxhkd")
  done
  # 跳过 sxhkd 实际加载的插件派生文件（conf.d 链接 / 第三方拼接），避免无标签副本先占键位
  for f in "${SXHKD_CONF_FILES[@]}"; do
    [ "$f" -ef "$_PLUGIN_OUT_SXHKD" ] && continue
    for dir in "${PLUGIN_ACTIVE_DIRS[@]}"; do
      [ "$f" -ef "$dir/bindings.sxhkd" ] && continue 2
    done
    printf '%s\t\n' "$f"
  done
  for f in "${plugin_files[@]}"; do
    dir="${f%/bindings.sxhkd}"
    name=""
    while IFS= read -r line; do
      case "$line" in
        name=*)
          name="${line#name=}"
          name="${name//$'\t'/ }"
          break
          ;;
      esac
    done < "$dir/plugin.conf"
    printf '%s\t%s\n' "$f" "$name"
  done
}

# 同一键位取首次出现（即 sxhkd 加载顺序）；解析/去重/标签/美化交给一次 Python 引擎
keys_rows() {
  local file label key word meta="" has_files=0
  while IFS=$'\t' read -r file label; do
    has_files=1
    printf -v meta '%sF\t%s\t%s\n' "$meta" "$file" "$label"
  done < <(_keys_files)
  [ "$has_files" = 1 ] || return 0
  for key in "${!KEYS_LABEL[@]}"; do
    printf -v meta '%sL\t%s\t%s\n' "$meta" "$key" "${KEYS_LABEL[$key]}"
  done
  for word in "${!KEYS_DISPLAY[@]}"; do
    printf -v meta '%sD\t%s\t%s\n' "$meta" "$word" "${KEYS_DISPLAY[$word]}"
  done
  local -a opts=()
  [ "$KEYS_SHOW_ALL" = 1 ] && opts+=(--all)
  [ "$KEYS_ALIGN" = 1 ] && opts+=(--align)
  _KEYS_META="$meta" python3 "$KEYS_CMD" --rows "${opts[@]}"
}

keys_cli() {
  args.init "快捷键数据：一行一个「键位<TAB>描述<TAB>命令」"
  args.add_options "all" "" "列出 sxhkd 加载到的全部键位（含用户自己的）"
  args.add_options "align" "" "按显示宽度对齐前两列，并附带原始命令列（TUI 用）"
  args.process "$@"
  args.has "--all" && KEYS_SHOW_ALL=1
  args.has "--align" && KEYS_ALIGN=1
  keys_rows
}
