#!/usr/bin/env bash
# ui-wallpaper.sh - 壁纸：列出 / 当前 / 预览 / 套用 / 按时段刷新

import core/args config api/notify/api log

# 图源 / 后端 / 状态文件按需解析：模块级读配置会让每个 omakase 进程都 fork 一次。环境变量优先。
WALLPAPER_DIR="${WALLPAPER_DIR:-}"
WALLPAPER_CMD="${WALLPAPER_CMD:-}"
WALLPAPER_STATE_FILE="${WALLPAPER_STATE_FILE:-}"

_wallpaper_config() {
  if [ -z "$WALLPAPER_DIR" ]; then
    # 配置 wallpaper_dir > 仓库内 submodule > XDG 里的旧位置
    WALLPAPER_DIR="$(omakase_conf wallpaper_dir)"
    local dir
    if [ -z "$WALLPAPER_DIR" ]; then
      for dir in "$OMAKASE_HOME/vendor/dynamic-wallpaper/images" "$XDG_DATA_HOME/dynamic-wallpaper/images"; do
        [ -d "$dir" ] && {
          WALLPAPER_DIR="$dir"; break
        }
      done
    fi
  fi
  if [ -z "$WALLPAPER_CMD" ]; then
    WALLPAPER_CMD="$(omakase_conf wallpaper_command)"
    [ -n "$WALLPAPER_CMD" ] || WALLPAPER_CMD="$OMAKASE_HOME/bin/dwall"
  fi
  [ -n "$WALLPAPER_STATE_FILE" ] || WALLPAPER_STATE_FILE="$(path.state_dir)/wallpaper/current"
}

wallpaper_list() {
  _wallpaper_config
  [ -d "$WALLPAPER_DIR" ] || return 0
  find "$WALLPAPER_DIR" -maxdepth 1 -mindepth 1 -type d -printf '%f\n' | sort
}

wallpaper_current() {
  _wallpaper_config
  [ -f "$WALLPAPER_STATE_FILE" ] && cat "$WALLPAPER_STATE_FILE"
  return 0
}

wallpaper_save() {
  _wallpaper_config
  mkdir -p "$(dirname "$WALLPAPER_STATE_FILE")"
  printf '%s\n' "$1" > "$WALLPAPER_STATE_FILE"
}

wallpaper_validate() {
  case "${1:-}" in '' | */* | *..*) return 1 ;; esac
  _wallpaper_config
  [ -d "$WALLPAPER_DIR/$1" ]
}

# 菜单层画预览用：固定取 12 点图，找不到就输出空
wallpaper_preview() {
  _wallpaper_config
  local style="${1:-}" base="$WALLPAPER_DIR" ext img
  [ -n "$style" ] && [ -n "$base" ] || return 0
  for ext in jpg png; do
    img="$base/$style/12.$ext"
    if [ -f "$img" ]; then
      printf '%s' "$img"
      return 0
    fi
  done
  return 0
}

# 不写状态、不碰调度，只让当前时段那张图生效
wallpaper_refresh() {
  _wallpaper_config
  local style
  style="$(wallpaper_current)"
  if [ -z "$style" ]; then
    printf 'wallpaper_refresh: 没有记录风格，跳过（先跑一次 `omakase ui-wallpaper`）\n' >&2
    return 2
  fi
  wallpaper_validate "$style" || {
    printf 'wallpaper_refresh: 风格 %s 不存在，跳过\n' "$style" >&2
    return 1
  }
  WALLPAPER_DIR="$WALLPAPER_DIR" "$WALLPAPER_CMD" -s "$style"
}

wallpaper_apply() {
  _wallpaper_config
  local style="$1"
  wallpaper_validate "$style" || return 1
  WALLPAPER_DIR="$WALLPAPER_DIR" "$WALLPAPER_CMD" -s "$style" || return 1
  wallpaper_save "$style"
}

wallpaper_switch() { # <风格>：带提示的套用
  local style="$1"
  if ! wallpaper_validate "$style"; then
    notify_error "壁纸风格 '$style' 不存在，已忽略"
    return 1
  fi
  wallpaper_apply "$style" || return 1
  notify "已切换壁纸风格: $style"
}

wallpaper_cli() {
  args.init "换壁纸：--list 列风格、--current 看当前、给风格名直接换"
  args.add_options "list" "l" "列出风格，一行一个"
  args.add_options "current" "c" "打印当前风格"
  args.add_options "preview" "p" "打印某个风格预览图的路径" "VALUE"
  args.add_options "ARG" "风格名" "要切换到的壁纸风格"
  args.process "$@"
  # shellcheck disable=SC2155 # nameref 拆两句会变成给目标赋值
  declare -n pos=$(args.args)
  if args.has "-l" "--list"; then
    wallpaper_list
    return 0
  fi
  if args.has "-c" "--current"; then
    wallpaper_current
    return 0
  fi
  if args.has "-p" "--preview"; then
    wallpaper_preview "$(args.get "-p" "--preview")"
    return 0
  fi
  if [ "${#pos[@]}" -gt 0 ]; then
    wallpaper_switch "${pos[0]}"
    return
  fi
  args.show_help >&2
  return 1
}

wallpaper_refresh_cli() {
  local log_file
  log_file="$(log.path wallpaper)"
  mkdir -p "$(dirname "$log_file")"
  log.trim "$log_file"
  local rc=0
  wallpaper_refresh >> "$log_file" 2>&1 || rc=$?
  case "$rc" in
    0) log.write wallpaper "refresh ok" ;;
    2)
      log.write wallpaper "还没选过壁纸风格，跳过"
      return 2
      ;;
    *)
      log.write wallpaper "refresh failed（见上方输出）"
      return 1
      ;;
  esac
  return 0
}
