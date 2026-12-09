#!/usr/bin/env bash
# setting-keybindings.sh - 快捷键一览：选中即执行对应命令
#
#   不带参数   只列框架提供的键位（hooks/omakase.sxhkd + 第一方插件的 bindings.sxhkd）
#   --all      列出 sxhkd 加载到的全部键位（含用户自己的）

set -euo pipefail

source "${OMAKASE_HOME:-$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/..}/lib/bootstrap.sh"
source "$OMAKASE_HOME/lib/ui.sh"
source "$OMAKASE_HOME/lib/sxhkd.sh"
source "$OMAKASE_HOME/lib/plugins.sh" # 键位一览包含插件提供的键位
ui_boot "$@"

SXHKD_CMD="$OMAKASE_HOME/lib/py/sxhkd-shortcuts.py"
ALIGN_CMD="$OMAKASE_HOME/lib/py/column_align.py"

# 框架自己的键位说明；插件提供的键位不写在这里（标签用插件自己的 name）
declare -A SHORTCUTS=(
  ["super + semicolon"]="设置菜单"
  ["super + k"]="快捷键一览"
  ["super + Escape"]="重载快捷键"
)

SHOW_ALL=0
for arg in "$@"; do
  [ "$arg" = "--all" ] && SHOW_ALL=1
done

# 插件的键位片段 -> 插件名（描述用插件自己的 name，不在系统侧写死标签）
# conf.d 里是软链，先解析真实路径再比对
plugin_label_for_file() { # <sxhkd 片段路径>
  local id target
  target="$(readlink -f "$1" 2>/dev/null)" || return 0
  while IFS= read -r id; do
    [ "$(readlink -f "$(plugin_dir "$id")/bindings.sxhkd" 2>/dev/null)" = "$target" ] && {
      plugin_field "$id" name
      return 0
    }
  done < <(plugin_ids)
  return 0 # 非插件片段：给空标签，别让调用方在 set -e 下被沙死
}

declare -A KEY_DISPLAY=([super]="Super" [alt]="Alt" [ctrl]="Ctrl" [shift]="Shift" [semicolon]=";" [Print]="PrtSc")

prettify_key() {
  local key="$1" word out=""
  for word in $key; do
    out+="${KEY_DISPLAY[$word]:-$word} "
  done
  printf '%s' "${out% }"
}

# 输出 "键位<TAB>描述<TAB>命令"：键位按 sxhkd 加载顺序，同一键位取首次出现
# 文件来源：sxhkd 实际加载的配置 + 仓库里第一方插件的静态键位片段（未安装也能列）
key_files() {
  sxhkd_conf_files
  # 只列当前可用的插件：未启用的第三方插件挂了键位也会一按就报错
  local id
  while IFS= read -r id; do
    if ! plugin_first_party "$id" && ! plugin_enabled "$id"; then continue; fi
    [ -f "$(plugin_dir "$id")/bindings.sxhkd" ] && printf '%s\n' "$(plugin_dir "$id")/bindings.sxhkd"
  done < <(plugin_ids)
}

key_rows() {
  local file key cmd plugin_label label
  local -A seen=()
  while IFS= read -r file; do
    plugin_label="$(plugin_label_for_file "$file")"
    while IFS=$'\t' read -r key cmd; do
      [ -n "$key" ] || continue
      [ -n "${seen[$key]:-}" ] && continue
      seen["$key"]=1
      label="${SHORTCUTS[$key]:-${plugin_label:-}}"
      [ -n "$label" ] || [ "$SHOW_ALL" = 1 ] || continue
      printf '%s\t%s\t%s\n' "$(prettify_key "$key")" "$label" "$cmd"
    done < <("$SXHKD_CMD" "$file")
  done < <(key_files)
}

show_shortcuts() {
  local rows display cmd choice
  rows="$(key_rows)"
  [ -n "$rows" ] || { omakase notify -e "没找到可显示的键位（sxhkd 配置为空）"; return 1; }
  display="$(printf '%s\n' "$rows" | python3 "$ALIGN_CMD")"
  choice="$(select_ui -p "快捷键（回车执行）" -d "$display")" || exit 0
  [ -n "$choice" ] || exit 0
  cmd="${choice##*$'\t'}"
  [ -n "$cmd" ] || exit 0
  setsid bash -c "$cmd" >/dev/null 2>&1 </dev/null &
  exit "$MENU_EXIT_ALL"
}

show_shortcuts
