#!/usr/bin/env bash
# setting-keybindings.sh - 快捷键一览：选中即执行对应命令
#
#   不带参数   只列框架提供的键位（hooks/omakase.sxhkd）＋ 音量/亮度/截图
#   --all      列出 sxhkd 加载到的全部键位（含用户自己的）

set -euo pipefail

source "${OMAKASE_HOME:-$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/..}/lib/bootstrap.sh"
source "$OMAKASE_HOME/lib/menu.sh"
source "$OMAKASE_HOME/lib/sxhkd.sh"
ui_boot "$@"

SXHKD_CMD="$OMAKASE_HOME/lib/sxhkd-shortcuts.py"
ALIGN_CMD="$OMAKASE_HOME/lib/column_align.py"

declare -A SHORTCUTS=(
  ["super + semicolon"]="设置菜单"
  ["super + k"]="快捷键一览"
  ["super + b"]="蓝牙管理"
  ["super + Escape"]="重载快捷键"
  ["Print"]="区域截图"
  ["shift + Print"]="全屏截图"
  ["ctrl + Print"]="区域截图（仅复制）"
  ["ctrl + shift + Print"]="全屏截图（仅复制）"
  ["XF86AudioRaiseVolume"]="音量 +"
  ["XF86AudioLowerVolume"]="音量 -"
  ["XF86AudioMute"]="静音"
  ["XF86MonBrightnessUp"]="亮度 +"
  ["XF86MonBrightnessDown"]="亮度 -"
)

SHOW_ALL=0
for arg in "$@"; do
  [ "$arg" = "--all" ] && SHOW_ALL=1
done

declare -A KEY_DISPLAY=([super]="Super" [alt]="Alt" [ctrl]="Ctrl" [shift]="Shift" [semicolon]=";" [Print]="PrtSc")

prettify_key() {
  local key="$1" word out=""
  for word in $key; do
    out+="${KEY_DISPLAY[$word]:-$word} "
  done
  printf '%s' "${out% }"
}

# 输出 "键位<TAB>描述<TAB>命令"：键位按 sxhkd 加载顺序，同一键位取首次出现
key_rows() {
  local file key cmd
  local -A seen=()
  while IFS= read -r file; do
    while IFS=$'\t' read -r key cmd; do
      [ -n "$key" ] || continue
      [ -n "${seen[$key]:-}" ] && continue
      seen["$key"]=1
      if [ "$SHOW_ALL" = 0 ] && [ -z "${SHORTCUTS[$key]:-}" ]; then continue; fi
      printf '%s\t%s\t%s\n' "$(prettify_key "$key")" "${SHORTCUTS[$key]:-}" "$cmd"
    done < <("$SXHKD_CMD" "$file")
  done < <(sxhkd_conf_files)
}

show_shortcuts() {
  local rows display cmd choice
  rows="$(key_rows)"
  [ -n "$rows" ] || { notify_error "没找到可显示的键位（sxhkd 配置为空）"; return 1; }
  display="$(printf '%s\n' "$rows" | python3 "$ALIGN_CMD")"
  choice="$(select_ui -p "快捷键（回车执行）" -d "$display")" || exit 0
  [ -n "$choice" ] || exit 0
  cmd="${choice##*$'\t'}"
  [ -n "$cmd" ] || exit 0
  setsid bash -c "$cmd" >/dev/null 2>&1 </dev/null &
  exit "$MENU_EXIT_ALL"
}

show_shortcuts
