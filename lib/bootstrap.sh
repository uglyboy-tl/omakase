#!/usr/bin/env bash
# bootstrap.sh - 系统内脚本的公共前置：定位仓库根、导出 XDG 变量、加载 log/config。
#
# 用法：`..` 的层数按脚本自身深度定，下面的 <..> 自己替换：
#   settings/*.sh                        <..> = /..
#   services/<组>/<脚本>                  <..> = /../..
#   source "${OMAKASE_HOME:-$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")<..>}/lib/bootstrap.sh"
# 会开选择界面的脚本再多一行 source lib/ui.sh（select_ui / menu_loop / ui_boot）。
#
# 沙盒：产物与状态改写到别处；reload 命令走 sh -c，故必须导出。
# 插件不走这里：它们只调 `omakase` 子命令（conf / notify / osd）。

[[ -n "${_BOOTSTRAP_LOADED:-}" ]] && return 0
_BOOTSTRAP_LOADED=1

: "${OMAKASE_HOME:=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)}"
export OMAKASE_HOME

: "${OMAKASE_CONFIG_HOME:=${XDG_CONFIG_HOME:-$HOME/.config}}"
: "${OMAKASE_STATE_HOME:=${XDG_STATE_HOME:-$HOME/.local/state}}"
: "${XDG_CONFIG_HOME:=$OMAKASE_CONFIG_HOME}"
: "${XDG_DATA_HOME:=$HOME/.local/share}"
: "${XDG_STATE_HOME:=$OMAKASE_STATE_HOME}"
: "${XDG_CACHE_HOME:=$HOME/.cache}"
XDG_CONFIG_HOME="$OMAKASE_CONFIG_HOME"
XDG_STATE_HOME="$OMAKASE_STATE_HOME"
export OMAKASE_CONFIG_HOME OMAKASE_STATE_HOME
export XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME

source "$OMAKASE_HOME/lib/log.sh"
source "$OMAKASE_HOME/lib/config.sh"
