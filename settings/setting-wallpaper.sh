#!/usr/bin/env bash
# setting-wallpaper.sh - 壁纸风格切换：选择 → 应用

set -euo pipefail

source "${OMAKASE_HOME:-$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/..}/lib/bootstrap.sh"
source "$OMAKASE_HOME/lib/wallpaper.sh"
ui_boot "$@"

ARGS=()
for arg in "$@"; do
  case "$arg" in
    --gui | --tui) ;;
    *) ARGS+=("$arg") ;;
  esac
done

wallpaper_switch() { # <风格>
  local style="$1"
  if ! wallpaper_validate "$style"; then
    notify_error "壁纸风格 '$style' 不存在，已忽略"
    return 1
  fi
  wallpaper_apply "$style" || return 1
  notify "已切换壁纸风格: $style"
}

loop_mode() {
  while true; do
    local current choice
    current="$(wallpaper_current)"
    choice="$(select_ui \
      -p "当前壁纸：${current:-无}" \
      -d "$(wallpaper_list)" \
      -s "$current" \
      -i "\"$OMAKASE_HOME/lib/wallpaper-image.sh\" {}")" || exit 0
    [ -n "$choice" ] || exit 0
    wallpaper_switch "$choice" || continue
  done
}

case "${ARGS[0]:-}" in
  '') loop_mode ;;
  *) wallpaper_switch "${ARGS[0]}" ;;
esac
