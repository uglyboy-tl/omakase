#!/usr/bin/env bash
# show.sh - 内容展示层：把带 ANSI 颜色的命令输出统一展示（TUI=fzf 预览窗，GUI=rofi 只读窗）

[[ -n "${_SHOW_LOADED:-}" ]] && return 0
_SHOW_LOADED=1

# 被入口脚本 source 时 OMAKASE_HOME 已就位；单独 source 时自定位到仓库根
: "${OMAKASE_HOME:=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)}"
export OMAKASE_HOME

_show_colors_file() {
  local state_dir="${XDG_STATE_HOME:-$HOME/.local/state}"
  local theme_name
  theme_name="$(cat "$state_dir/omakase/theme/current" 2>/dev/null)"
  if [ -z "$theme_name" ]; then
    theme_name="$(ls "$OMAKASE_HOME/share/themes/colors" 2>/dev/null | sort | head -n1)"
  fi
  printf '%s\n' "$OMAKASE_HOME/share/themes/colors/$theme_name/colors.toml"
}

_show_parse_args() {
  _SHOW_CMD="$1"; shift
  _SHOW_PROMPT="预览"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --prompt) _SHOW_PROMPT="$2"; shift 2 ;;
      *) shift ;;
    esac
  done
}

show_terminal() {
  _show_parse_args "$@"
  [ -n "$_SHOW_CMD" ] || { echo "show_terminal: 缺少命令" >&2; return 1; }

  local converter="$OMAKASE_HOME/lib/ansi-to-ansi.py"
  local colors_file; colors_file="$(_show_colors_file)"
  local placeholder="(预览) - 按 Esc/← 返回"

  echo "$placeholder" | fzf \
    --prompt "$_SHOW_PROMPT " \
    --height 100% \
    --border \
    --no-sort \
    --no-input \
    --preview "eval $_SHOW_CMD 2>/dev/null | python3 $converter --colors $colors_file 2>/dev/null" \
    --preview-window "up:92%:wrap" \
    --bind "left:abort,right:accept,esc:abort" \
    >/dev/null 2>&1 || true
}

show_gui() {
  _show_parse_args "$@"
  [ -n "$_SHOW_CMD" ] || { echo "show_gui: 缺少命令" >&2; return 1; }

  local converter="$OMAKASE_HOME/lib/ansi-to-pango.py"
  local rasi="${XDG_CONFIG_HOME:-$HOME/.config}/rofi/omakase-viewer.rasi"
  local colors_file; colors_file="$(_show_colors_file)"

  local -a theme_arg=()
  [ -f "$rasi" ] && theme_arg=(-theme "$rasi")
  eval "$_SHOW_CMD" 2>/dev/null \
    | python3 "$converter" --colors "$colors_file" 2>/dev/null \
    | rofi -dmenu -markup-rows -no-custom "${theme_arg[@]}" \
        -p "$_SHOW_PROMPT" >/dev/null 2>&1 || true
}

show_content() {
  case "${SELECTOR_UI:-tui}" in
    gui) show_gui "$@" ;;
    *)   show_terminal "$@" ;;
  esac
}
