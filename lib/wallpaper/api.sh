#!/usr/bin/env bash
# wallpaper/api.sh - 壁纸引擎：能力实现 + `omakase wall` 的命令行入口

[[ -n "${_WALLPAPER_LOADED:-}" ]] && return 0
_WALLPAPER_LOADED=1

: "${XDG_DATA_HOME:=$HOME/.local/share}"
: "${XDG_STATE_HOME:=$HOME/.local/state}"
: "${OMAKASE_HOME:=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../.." && pwd)}"
export OMAKASE_HOME

source "$OMAKASE_HOME/lib/config.sh"
source "$OMAKASE_HOME/lib/log.sh"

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
    return 2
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

# omakase wall [--refresh] [风格名]
wallpaper_cli() {
  # --refresh = 只重设当前风格的当前时段图（systemd timer 每小时调，不写状态、不碰调度）
  if [ "${1:-}" = "--refresh" ]; then
    local log_file
    log_file="$(omakase_log_path wallpaper)"
    omakase_log_trim "$log_file"
    mkdir -p "$(dirname "$log_file")"
    local rc=0
    wallpaper_refresh >>"$log_file" 2>&1 || rc=$?
    case "$rc" in
      0) omakase_log wallpaper "refresh ok" ;;
      2)
        omakase_log wallpaper "还没选过壁纸风格，跳过"
        return 2
        ;;
      *)
        omakase_log wallpaper "refresh failed（见上方输出）"
        return 1
        ;;
    esac
    return 0
  fi
  exec "$OMAKASE_HOME/settings/setting-wallpaper.sh" "$@"
}
