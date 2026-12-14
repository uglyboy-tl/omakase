#!/usr/bin/env bash
# menu-about.sh - 「关于」页：fastfetch 输出，缺失时用内置的系统信息
# 预览窗（show_content）只有这一页用，所以它就住在这里，不占公共层。

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/ui.sh"
args.init "关于页：系统信息与主题色"
args.add_options "gui" "" "用 rofi（有图形会话时的默认）"
args.add_options "tui" "" "用 fzf"
args.process "$@"
ui_boot

_show_colors_file() {
  local theme_name
  theme_name="$(omakase ui-theme --current 2> /dev/null)"
  if [ -z "$theme_name" ]; then
    theme_name="$(ls "$OMAKASE_HOME/themes/colors" 2> /dev/null | sort | head -n1)"
  fi
  printf '%s\n' "$OMAKASE_HOME/themes/colors/$theme_name/colors.toml"
}

_show_parse_args() {
  _SHOW_CMD="$1"; shift
  _SHOW_PROMPT="预览"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --prompt)
        _SHOW_PROMPT="$2"; shift 2
        ;;
      *) shift ;;
    esac
  done
}

show_terminal() {
  _show_parse_args "$@"
  [ -n "$_SHOW_CMD" ] || {
    echo "show_terminal: 缺少命令" >&2; return 1
  }

  local converter="$OMAKASE_HOME/lib/python/ansi_to_ansi.py"
  local colors_file
  colors_file="$(_show_colors_file)"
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
    > /dev/null 2>&1 || true
}

show_gui() {
  _show_parse_args "$@"
  [ -n "$_SHOW_CMD" ] || {
    echo "show_gui: 缺少命令" >&2; return 1
  }

  local converter="$OMAKASE_HOME/lib/python/ansi_to_pango.py"
  local rasi="${XDG_CONFIG_HOME:-$HOME/.config}/rofi/omakase-viewer.rasi"
  local colors_file
  colors_file="$(_show_colors_file)"

  local -a theme_arg=()
  [ -f "$rasi" ] && theme_arg=(-theme "$rasi")
  # fastfetch 的 logo 靠字符宽度对齐，主题里的 monospace 不一定是真等宽；这里写死一个
  eval "$_SHOW_CMD" 2> /dev/null |
    python3 "$converter" --colors "$colors_file" 2> /dev/null |
    rofi -dmenu -markup-rows -no-custom "${theme_arg[@]}" \
      -theme-str '* { font: "Maple Mono Normal CN 8"; }' \
      -p "$_SHOW_PROMPT" > /dev/null 2>&1 || true
}

show_content() {
  case "${SELECTOR_UI:-tui}" in
    gui) show_gui "$@" ;;
    *) show_terminal "$@" ;;
  esac
}

ABOUT_FALLBACK='printf "\033[1momakase\033[0m %s\n\n" "$(cat "$OMAKASE_HOME/VERSION" 2>/dev/null)"; printf "%-8s %s\n" 系统 "$(. /etc/os-release && printf %s "$PRETTY_NAME")" 内核 "$(uname -r)" 主机 "$(hostname)" 运行 "$(uptime -p)" 会话 "${XDG_SESSION_TYPE:-x11}" 桌面 "${XDG_CURRENT_DESKTOP:-?}" 终端 "$(command -v ghostty || command -v alacritty || command -v x-terminal-emulator || command -v xterm || echo 无)"'

about_command() {
  if command -v fastfetch > /dev/null 2>&1; then
    printf 'fastfetch --pipe false'
  else
    printf '%s' "$ABOUT_FALLBACK"
  fi
}

show_content "$(about_command)" --prompt "关于"
