#!/usr/bin/env bash
# setting-toggles.sh - 开关子菜单：列出「标签：开/关」，选中即翻转

set -euo pipefail

source "${OMAKASE_HOME:-$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/..}/lib/bootstrap.sh"
source "$OMAKASE_HOME/lib/ui.sh"
source "$OMAKASE_HOME/lib/toggles.sh"
ui_boot "$@"

toggle_items() {
  local key label state
  while IFS=$'\t' read -r key label state; do
    printf '%s：%s\n' "$label" "$(state_mark "$state")"
  done < <(toggles_lines)
}

# 按菜单行号定位 key：菜单项与 toggles_keys 同序，标签重名也不会取错
toggle_flip_item() { # <菜单项> <行号>
  local choice="$1" index="${2:--1}" keys key label new
  [ "$index" -ge 0 ] || return 0
  mapfile -t keys < <(toggles_keys)
  key="${keys[$index]:-}"
  [ -n "$key" ] || return 0
  label="$(toggle_label "$key")"
  if ! new="$(toggle_flip "$key")"; then
    omakase notify -e "开关 '$label' 切换失败（见日志）"
    return 0
  fi
  if [ "$new" = 1 ]; then
    omakase notify "已开启：$label"
  else
    omakase notify "已关闭：$label"
  fi
}

menu_loop "开关" toggle_items toggle_flip_item
