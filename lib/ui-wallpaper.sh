#!/usr/bin/env bash
# ui-wallpaper.sh - 动态壁纸：风格 / 当前小时选图 / 整点刷新 / 直接投递图片
# 后端细节在 sys/wallpaper，不读 wallpaper_backend、不碰预设命令。

import core/args core/path layer api/notify log sys/wallpaper

_WALLPAPER_DYNAMIC_DEFAULT_DIR="$OMAKASE_HOME/vendor/dynamic-wallpaper/images"
_WALLPAPER_DYNAMIC_DIR="${WALLPAPER_DIR:-$_WALLPAPER_DYNAMIC_DEFAULT_DIR}"
path.config_dir _WALLPAPER_DYNAMIC_CONFIG_DIR
_WALLPAPER_DYNAMIC_USER_DIR="${WALLPAPER_USER_DIR:-$_WALLPAPER_DYNAMIC_CONFIG_DIR/wallpaper}"
_WALLPAPER_DYNAMIC_USER_DIR="${_WALLPAPER_DYNAMIC_USER_DIR%/}"
path.state_dir _WALLPAPER_DYNAMIC_STATE_DIR
_WALLPAPER_DYNAMIC_STATE="${WALLPAPER_STATE_FILE:-$_WALLPAPER_DYNAMIC_STATE_DIR/wallpaper/current}"

_WALLPAPER_CURRENT=""

wallpaper_error() {
  if [ "${WALLPAPER_QUIET:-0}" = 1 ]; then
    printf '%s\n' "$*" >&2
  else
    notify_error "$*"
  fi
}

_wallpaper_require_backend() {
  sys_wallpaper_backend_available && return 0
  wallpaper_error "${WALLPAPER_ERROR:-壁纸后端不可用}"
  return 1
}

# 风格名 -> 目录。用户目录同名整只覆盖仓库内置风格；图片是否齐全归 doctor
_wallpaper_style_dir() { # <风格>
  layer_find "${1:-}" "" "$_WALLPAPER_DYNAMIC_USER_DIR" "$_WALLPAPER_DYNAMIC_DIR"
}

# 风格目录里某个小时的那张图（jpg/png 任取其一）；缺这个小时就往前找、回绕
_wallpaper_image() { # <风格目录> <小时>
  local offset h ext
  REPLY=""
  for ((offset = 0; offset < 24; offset++)); do
    h=$(((10#$2 - offset + 24) % 24))
    for ext in jpg png; do
      if [ -f "$1/$h.$ext" ]; then
        REPLY="$1/$h.$ext"
        return 0
      fi
    done
  done
  return 1
}

# 仓库内置 + 用户目录合并；同名只列一次（谁生效由 _wallpaper_style_dir 决定）
wallpaper_list() {
  layer_list "" "$_WALLPAPER_DYNAMIC_DIR" "$_WALLPAPER_DYNAMIC_USER_DIR"
}

# 默认风格：优先内置目录里按名字排第一个；内置为空时才退到合并列表（含用户风格）；有没有图归 doctor
wallpaper_default_style() {
  local style
  IFS= read -r style < <(layer_list "" "$_WALLPAPER_DYNAMIC_DIR") || style=""
  if [ -z "$style" ]; then
    IFS= read -r style < <(wallpaper_list) || return 1
  fi
  [ -n "$style" ] || return 1
  printf '%s\n' "$style"
}

# 当前风格读进 _WALLPAPER_CURRENT（不 fork，也不读配置：读状态文件不需要）
_wallpaper_read_current() {
  _WALLPAPER_CURRENT=""
  [ -f "$_WALLPAPER_DYNAMIC_STATE" ] || return 0
  IFS= read -r _WALLPAPER_CURRENT < "$_WALLPAPER_DYNAMIC_STATE" || true
}

wallpaper_current() {
  _wallpaper_read_current
  [ -n "$_WALLPAPER_CURRENT" ] && printf '%s\n' "$_WALLPAPER_CURRENT"
  return 0
}

wallpaper_save() { # <风格>
  mkdir -p "$(dirname "$_WALLPAPER_DYNAMIC_STATE")"
  printf '%s\n' "$1" > "$_WALLPAPER_DYNAMIC_STATE"
}

wallpaper_validate() { # <风格>
  _wallpaper_style_dir "${1:-}"
}

wallpaper_preview() { # <风格>：预览缩略图路径写 REPLY（固定按 12 点取，缺则回退）
  REPLY=""
  _wallpaper_style_dir "${1:-}" || return 0
  local dir="$REPLY"
  _wallpaper_image "$dir" 12 || return 0
}

# 调后端投递单张图片：动态层不认识 feh/gsettings 等细节
_wallpaper_apply_image() { # <图片>
  if ! sys_wallpaper_backend_set "$1"; then
    wallpaper_error "${WALLPAPER_ERROR:-设壁纸失败}"
    return 1
  fi
}

# 用已解析的风格目录设当前时段那张图（不写状态）
_wallpaper_apply_current_hour() { # <风格目录>
  local hour
  hour="$(date +%-H)"
  _wallpaper_image "$1" "$hour" || {
    wallpaper_error "壁纸风格里没有图片（需要 0.jpg…23.jpg）"
    return 1
  }
  _wallpaper_apply_image "$REPLY"
}

wallpaper_set_image() { # <风格>：按当前时段设图，不写状态
  local style="${1:-}" dir
  _wallpaper_style_dir "$style" || {
    wallpaper_error "壁纸风格 '$style' 不存在"
    return 1
  }
  dir="$REPLY"
  _wallpaper_apply_current_hour "$dir"
}

wallpaper_apply() { # <风格>：设图并记下风格
  wallpaper_set_image "${1:-}" || return 1
  wallpaper_save "${1:-}"
}

wallpaper_switch() { # <风格>：套用并通知
  wallpaper_apply "${1:-}" || return 1
  notify "已切换壁纸风格: $1"
}

wallpaper_refresh() {
  local style def dir
  _wallpaper_read_current
  style="$_WALLPAPER_CURRENT"
  if [ -z "$style" ]; then
    printf 'wallpaper_refresh: 没有记录风格，跳过（先跑一次 `omakase ui-wallpaper`）\n' >&2
    return 2
  fi
  if ! _wallpaper_style_dir "$style"; then
    def="$(wallpaper_default_style)" || {
      wallpaper_error "当前风格 '$style' 不存在，也找不到内置默认风格"
      return 1
    }
    printf 'wallpaper_refresh: 当前风格 %s 不存在，改用默认风格 %s\n' "$style" "$def" >&2
    _wallpaper_style_dir "$def" || return 1
  fi
  dir="$REPLY"
  _wallpaper_apply_current_hour "$dir"
}

# 一次进程返回全部「风格<TAB>预览图」（用户目录与 style_dir 同序优先）
wallpaper_previews() {
  local style dir
  while IFS= read -r style; do
    dir="$_WALLPAPER_DYNAMIC_USER_DIR/$style"
    [ -d "$dir" ] || dir="$_WALLPAPER_DYNAMIC_DIR/$style"
    _wallpaper_image "$dir" 12 || continue
    printf '%s\t%s\n' "$style" "$REPLY"
  done < <(wallpaper_list)
}

wallpaper_cli() {
  args.init "动态壁纸：列出/切换风格、预览、按当前时段刷新"
  args.add_options "available" "" "检查壁纸后端能力是否可用"
  args.add_options "list" "l" "列出风格，一行一个"
  args.add_options "current" "c" "打印当前风格"
  args.add_options "preview" "p" "打印某个风格预览图的路径；给 all 列出全部（风格<TAB>路径）" "VALUE"
  args.add_options "refresh" "r" "按当前风格重设一次（定时器与登录时用，不写状态）"
  args.add_options "set-image" "" "只投递一张图片路径（不记录风格/状态）" "PATH"
  args.add_options "ARG" "风格名" "要切换到的动态壁纸风格"
  args.process "$@"
  local _args_name preview_arg="" image_arg=""
  args.args _args_name
  declare -n pos="$_args_name"

  if args.has "--available"; then
    sys_wallpaper_backend_available
    return
  fi

  if args.has "-c" "--current"; then
    wallpaper_current
    return
  fi
  if args.has "-l" "--list"; then
    wallpaper_list
    return
  fi
  if args.has "-p" "--preview"; then
    args.get.into preview_arg "-p" "--preview"
    if [ "$preview_arg" = all ]; then
      wallpaper_previews || return 1
    else
      wallpaper_preview "$preview_arg" || return 1
      if [ -n "$REPLY" ]; then printf '%s\n' "$REPLY"; fi
    fi
    return 0
  fi

  # 壁纸域特有：直接投递图片、定时刷新、切换风格（需要可用后端）
  if args.has "--set-image"; then
    args.get.into image_arg "--set-image" || true
    _wallpaper_require_backend || return 1
    _wallpaper_apply_image "$image_arg" || return 1
    return 0
  fi
  if args.has "-r" "--refresh"; then
    _wallpaper_require_backend || return 1
    _wallpaper_refresh_log
    return
  fi
  if [ "${#pos[@]}" -gt 0 ]; then
    _wallpaper_require_backend || return 1
    wallpaper_switch "${pos[0]}"
    return
  fi
  args.show_help >&2
  return 1
}

# 定时器/登录路径：输出进日志文件；0 成功 / 2 跳过 / 1 失败
_wallpaper_refresh_log() {
  local log_file rc=0
  log_file="$(log.path wallpaper)"
  mkdir -p "$(dirname "$log_file")"
  log.trim "$log_file"
  WALLPAPER_QUIET=1 wallpaper_refresh >> "$log_file" 2>&1 || rc=$?
  case "$rc" in
    0) log.write wallpaper "refresh ok" ;;
    2)
      log.write wallpaper "跳过"
      return 2
      ;;
    *)
      log.write wallpaper "refresh failed（见上方输出）"
      return 1
      ;;
  esac
  return 0
}
