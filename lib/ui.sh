#!/usr/bin/env bash
# ui.sh - 会开选择界面的脚本才需要：select_ui / menu_loop / ui_boot
# 常驻进程、初始化脚本、命令行工具都不该加载这一层。

[[ -n "${_UI_LOADED:-}" ]] && return 0
_UI_LOADED=1

source "$OMAKASE_HOME/lib/selectors.sh"
source "$OMAKASE_HOME/lib/menu.sh"

# ui_boot - 选择界面：显式 --gui/--tui > 继承的 SELECTOR_UI > 自动（rofi 优先，fzf 兜底）。
# 只有会开界面的脚本才调它；GUI 模式下顺带接管 stdout（见 epipe_init）。
ui_boot() {
  local want="${SELECTOR_UI:-auto}" arg
  for arg in "$@"; do
    case "$arg" in
      --gui) want=gui ;;
      --tui) want=tui ;;
    esac
  done
  if [ "$want" = "auto" ]; then
    want="$(selector_available_ui || printf 'gui')"
  fi
  SELECTOR_UI="$want"
  export SELECTOR_UI
  if [ "$SELECTOR_UI" = gui ]; then
    epipe_init
  fi
}
