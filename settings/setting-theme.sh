#!/usr/bin/env bash
# setting-theme.sh - 主题切换：选择 → 渲染 → 重载

set -euo pipefail

source "${OMAKASE_HOME:-$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/..}/lib/bootstrap.sh"
source "$OMAKASE_HOME/lib/ui.sh"
source "$OMAKASE_HOME/lib/render.sh"
ui_boot "$@"

# 界面参数交给 ui_boot，主题名取剩下第一个位置参数
ARGS=()
for arg in "$@"; do
  case "$arg" in
    --gui | --tui) ;;
    *) ARGS+=("$arg") ;;
  esac
done

STATE_FILE="$XDG_STATE_HOME/omakase/theme/current"

theme_list() { find "$COLORS_DIR" -maxdepth 1 -mindepth 1 -type d -printf '%f\n' | sort; }

theme_current() {
  [ -f "$STATE_FILE" ] && cat "$STATE_FILE"
  return 0
}

theme_apply() { # <主题名>
  local theme="$1"
  if [ ! -f "$COLORS_DIR/$theme/colors.toml" ]; then
    omakase notify -e "主题 '$theme' 不存在，已忽略"
    return 1
  fi
  render_theme "$theme" || return 1
  mkdir -p "$(dirname "$STATE_FILE")"
  printf '%s\n' "$theme" > "$STATE_FILE"
  reload_theme || true   # 单个应用重载失败不中断切换（原因已在 reload_theme 里报出）
  omakase notify "已切换到主题: $theme"
}

loop_mode() {
  while true; do
    local current choice
    current="$(theme_current)"
    choice="$(select_ui \
      -p "当前主题：${current:-无}" \
      -d "$(theme_list)" \
      -s "$current" \
      -i "printf '%s' \"$COLORS_DIR\"/{}/preview.jpg")" || exit 0
    [ -n "$choice" ] || exit 0
    theme_apply "$choice" || continue
  done
}

case "${ARGS[0]:-}" in
  '') loop_mode ;;
  *) theme_apply "${ARGS[0]}" ;;
esac
