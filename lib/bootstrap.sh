#!/usr/bin/env bash
# bootstrap.sh - 入口脚本的公共前置：定位仓库根、加载库、接管输出、解析界面
#
# 用法：`..` 的层数按脚本自身深度定，下面的 <..> 自己替换：
#   settings/*.sh                        <..> = /..
#   plugins/<id>/<id>、services/<组>/<脚本>  <..> = /../..
#   source "${OMAKASE_HOME:-$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")<..>}/lib/bootstrap.sh"
#   ui_boot "$@"      # 需要选择界面时

[[ -n "${_BOOTSTRAP_LOADED:-}" ]] && return 0
_BOOTSTRAP_LOADED=1

: "${OMAKASE_HOME:=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)}"
export OMAKASE_HOME

: "${XDG_CONFIG_HOME:=$HOME/.config}"
: "${XDG_DATA_HOME:=$HOME/.local/share}"
: "${XDG_STATE_HOME:=$HOME/.local/state}"
: "${XDG_CACHE_HOME:=$HOME/.cache}"

# 沙盒：产物与状态改写到别处；reload 命令走 sh -c，故必须导出
: "${OMAKASE_CONFIG_HOME:=$XDG_CONFIG_HOME}"
: "${OMAKASE_STATE_HOME:=$XDG_STATE_HOME}"
XDG_CONFIG_HOME="$OMAKASE_CONFIG_HOME"
XDG_STATE_HOME="$OMAKASE_STATE_HOME"
export XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME

source "$OMAKASE_HOME/lib/log.sh"
source "$OMAKASE_HOME/lib/config.sh"
source "$OMAKASE_HOME/lib/selectors.sh"
source "$OMAKASE_HOME/lib/notify.sh"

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
