#!/usr/bin/env bash
# wallpaper.sh - 壁纸引擎（无 UI，不含交互/提示逻辑）

[[ -n "${_WALLPAPER_LOADED:-}" ]] && return 0
_WALLPAPER_LOADED=1

: "${XDG_DATA_HOME:=$HOME/.local/share}"
: "${XDG_STATE_HOME:=$HOME/.local/state}"
: "${OMAKASE_HOME:=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)}"
export OMAKASE_HOME

source "$OMAKASE_HOME/lib/config.sh"

# 图源目录：配置 wallpaper_dir > 仓库内 submodule > XDG 里的旧位置
_omakase_wall_dir="$(omakase_conf wallpaper_dir)"
if [ -z "$_omakase_wall_dir" ]; then
  for _dir in "$OMAKASE_HOME/vendor/dynamic-wallpaper/images" "$XDG_DATA_HOME/dynamic-wallpaper/images"; do
    if [ -d "$_dir" ]; then _omakase_wall_dir="$_dir"; break; fi
  done
fi
WALLPAPER_DIR="${WALLPAPER_DIR:-$_omakase_wall_dir}"

WALLPAPER_CMD="${WALLPAPER_CMD:-$(omakase_conf wallpaper_command)}"
[ -n "$WALLPAPER_CMD" ] || WALLPAPER_CMD="$OMAKASE_HOME/bin/dwall"
WALLPAPER_STATE_FILE="${WALLPAPER_STATE_FILE:-$XDG_STATE_HOME/omakase/wallpaper/current}"
# 每小时轮换由 omakase-wallpaper.timer 调 `omakase wall --refresh` 完成。

wallpaper_list() {
  [ -d "$WALLPAPER_DIR" ] || return 0
  find "$WALLPAPER_DIR" -maxdepth 1 -mindepth 1 -type d -printf '%f\n' | sort
}

# 当前风格：只看状态文件（由 wallpaper_apply 写入）
wallpaper_current() {
  [ -f "$WALLPAPER_STATE_FILE" ] && cat "$WALLPAPER_STATE_FILE"
  return 0
}

wallpaper_save() {
  mkdir -p "$(dirname "$WALLPAPER_STATE_FILE")"
  printf '%s\n' "$1" > "$WALLPAPER_STATE_FILE"
}

wallpaper_validate() { [ -d "$WALLPAPER_DIR/$1" ]; }

# 按时段重设当前风格（timer 每小时调一次）：不写状态、不碰调度，只让当前时段那张图生效
wallpaper_refresh() {
  local style
  style="$(wallpaper_current)"
  if [ -z "$style" ]; then
    printf 'wallpaper_refresh: 没有记录风格，跳过（先跑一次 `omakase wall`）\n' >&2
    return 1
  fi
  wallpaper_validate "$style" || {
    printf 'wallpaper_refresh: 风格 %s 不存在，跳过\n' "$style" >&2
    return 1
  }
  WALLPAPER_DIR="$WALLPAPER_DIR" "$WALLPAPER_CMD" -s "$style"
}

# 套用风格（校验 → dwall → 存状态；无提示）
wallpaper_apply() {
  local style="$1"
  wallpaper_validate "$style" || return 1
  WALLPAPER_DIR="$WALLPAPER_DIR" "$WALLPAPER_CMD" -s "$style" || return 1
  wallpaper_save "$style"
}
