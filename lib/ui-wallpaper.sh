#!/usr/bin/env bash
# ui-wallpaper.sh - 壁纸：列出 / 当前 / 预览 / 套用 / 按时段刷新

import core/args config api/notify log

WALLPAPER_DEFAULT_CMD="@feh"

# 图源 / 后端命令 / 状态文件按需解析：模块级读配置会让每个 omakase 进程都 fork 一次。环境变量优先。
WALLPAPER_DIR="${WALLPAPER_DIR:-}"
WALLPAPER_CMD="${WALLPAPER_CMD:-}"
WALLPAPER_STATE_FILE="${WALLPAPER_STATE_FILE:-}"

# 内部结果用变量回传，不用 $( )：这些函数在每次换图时都会走，省一个子 shell 是一个
_WALLPAPER_STYLE_DIR=""
_WALLPAPER_IMAGE=""
_WALLPAPER_ESC=""
_WALLPAPER_CMD_RESOLVED=""

# 后端预设：配置里写 @名字 就等于写完整命令。带 {img} 的地方自己加引号（替换时原样代入）
declare -gA WALLPAPER_PRESETS=(
  [feh]='feh --bg-fill "{img}"'
  [hsetroot]='hsetroot -fill "{img}"'
  [nitrogen]='nitrogen --set-zoom-fill --save "{img}"'
  [xwallpaper]='xwallpaper --zoom "{img}"'
  [swww]='swww img "{img}"'
  [gnome]='gsettings set org.gnome.desktop.background picture-uri "file://{img}" &&
          { gsettings set org.gnome.desktop.background picture-uri-dark "file://{img}" || :; } &&
          { gsettings set org.gnome.desktop.screensaver picture-uri "file://{img}" || :; }'
  [cinnamon]='gsettings set org.cinnamon.desktop.background picture-uri "file://{img}"'
  [mate]='gsettings set org.mate.background picture-filename "{img}"'
  [xfce]='set -- $(xfconf-query -c xfce4-desktop -l | grep last-image$) || :;
         [ $# -gt 0 ] || { echo "没有 last-image 属性，壁纸未设置" >&2; exit 1; };
         for p in "$@"; do xfconf-query -c xfce4-desktop -p "$p" -s "{img}" || exit 1; done'
  [kde]='q=$(command -v qdbus || command -v qdbus6) || { echo "缺 qdbus/qdbus6" >&2; exit 1; }
        "$q" org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell.evaluateScript "var ds = desktops();
         for (i = 0; i < ds.length; i++) {
           ds[i].wallpaperPlugin = \"org.kde.image\";
           ds[i].currentConfigGroup = Array(\"Wallpaper\", \"org.kde.image\", \"General\");
           ds[i].writeConfig(\"Image\", \"file://{img}\");
         }"'
  [lxde]='p=$(command -v pcmanfm || command -v pcmanfm-qt) || { echo "缺 pcmanfm" >&2; exit 1; }
        "$p" --set-wallpaper="{img}"'
)

_wallpaper_config() {
  [ -n "$WALLPAPER_DIR" ] || WALLPAPER_DIR="$OMAKASE_HOME/vendor/dynamic-wallpaper/images"
  [ -n "$WALLPAPER_CMD" ] || WALLPAPER_CMD="$(omakase_conf wallpaper_command "$WALLPAPER_DEFAULT_CMD")"
  [ -n "$WALLPAPER_STATE_FILE" ] || WALLPAPER_STATE_FILE="$(path.state_dir)/wallpaper/current"
}

# 风格名 -> 目录。顺带挡住 ../ 之类的越界名
_wallpaper_style_dir() { # <风格>
  local style="${1:-}"
  _WALLPAPER_STYLE_DIR=""
  case "$style" in '' | */* | *..*) return 1 ;; esac
  _wallpaper_config
  [ -d "$WALLPAPER_DIR/$style" ] || return 1
  _WALLPAPER_STYLE_DIR="$WALLPAPER_DIR/$style"
}

# 风格目录里某个小时的那张图，jpg/png 任取其一
_wallpaper_image() { # <风格目录> <小时>
  local ext
  _WALLPAPER_IMAGE=""
  for ext in jpg png; do
    if [ -f "$1/$2.$ext" ]; then
      _WALLPAPER_IMAGE="$1/$2.$ext"
      return 0
    fi
  done
  return 1
}

# 报错：定时器里不能弹桌面通知（配置坏了会每小时打扰一次），只写 stderr 进日志
_wallpaper_error() {
  if [ "${WALLPAPER_QUIET:-0}" = 1 ]; then
    printf '%s\n' "$*" >&2
  else
    notify_error "$*"
  fi
}

# @预设 -> 完整命令
_wallpaper_backend_cmd() {
  local name="${WALLPAPER_CMD#@}"
  _WALLPAPER_CMD_RESOLVED=""
  if [ "$name" = "$WALLPAPER_CMD" ]; then
    _WALLPAPER_CMD_RESOLVED="$WALLPAPER_CMD"
    return 0
  fi
  _WALLPAPER_CMD_RESOLVED="${WALLPAPER_PRESETS["$name"]:-}"
  [ -n "$_WALLPAPER_CMD_RESOLVED" ] && return 0
  _wallpaper_error "未知的壁纸预设：@$name（可选：${!WALLPAPER_PRESETS[*]}）"
  return 1
}

# 转义成能塞进双引号字符串的形式
_wallpaper_escape() { # <字符串>
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//\$/\\\$}"
  s="${s//\`/\\\`}"
  _WALLPAPER_ESC="$s"
}

# 把图片塞进命令：写了 {img} 就代入，没写就追加。命令可含 && / 管道 / 重定向
_wallpaper_run() { # <命令> <图片>
  local cmd="$1" img="$2" restore=0
  if [[ $cmd == *'{img}'* ]]; then
    _wallpaper_escape "$img"
    # bash 5.2 的 patsub_replacement 会把替换串里的 & 当「匹配文本」，替换时临时关掉
    if shopt -q patsub_replacement; then
      restore=1
      shopt -u patsub_replacement
    fi
    cmd="${cmd//\{img\}/$_WALLPAPER_ESC}"
    [ "$restore" = 0 ] || shopt -s patsub_replacement
  else
    cmd="$cmd $(printf '%q' "$img")"
  fi
  bash -c "$cmd" && return 0
  _wallpaper_error "设壁纸失败：$cmd"
  return 1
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

wallpaper_save() { # <风格>
  _wallpaper_config
  mkdir -p "$(dirname "$WALLPAPER_STATE_FILE")"
  printf '%s\n' "$1" > "$WALLPAPER_STATE_FILE"
}

wallpaper_validate() { # <风格>
  _wallpaper_style_dir "${1:-}"
}

# 菜单画缩略图用：固定取 12 点那张
wallpaper_preview() { # <风格>
  _wallpaper_style_dir "${1:-}" || return 0
  _wallpaper_image "$_WALLPAPER_STYLE_DIR" 12 || return 0
  printf '%s' "$_WALLPAPER_IMAGE"
}

# 只让当前时段那张图生效：不写状态、不碰调度
wallpaper_set_image() { # <风格>
  local style="${1:-}" hour
  _wallpaper_style_dir "$style" || {
    _wallpaper_error "壁纸风格 '$style' 不存在"
    return 1
  }
  hour="$(date +%-H)"
  _wallpaper_image "$_WALLPAPER_STYLE_DIR" "$hour" || {
    _wallpaper_error "壁纸风格 '$style' 缺 ${hour} 点的图"
    return 1
  }
  _wallpaper_backend_cmd || return 1
  _wallpaper_run "$_WALLPAPER_CMD_RESOLVED" "$_WALLPAPER_IMAGE"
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
  local style
  style="$(wallpaper_current)"
  if [ -z "$style" ]; then
    printf 'wallpaper_refresh: 没有记录风格，跳过（先跑一次 `omakase ui-wallpaper`）\n' >&2
    return 2
  fi
  wallpaper_set_image "$style"
}

# 一次进程返回全部「风格<TAB>预览图」
wallpaper_previews() {
  local style
  while IFS= read -r style; do
    _wallpaper_style_dir "$style" || continue
    _wallpaper_image "$_WALLPAPER_STYLE_DIR" 12 || continue
    printf '%s\t%s\n' "$style" "$_WALLPAPER_IMAGE"
  done < <(wallpaper_list)
}

wallpaper_cli() {
  args.init "换壁纸：--list 列风格、--current 看当前、给风格名直接换"
  args.add_options "list" "l" "列出风格，一行一个"
  args.add_options "current" "c" "打印当前风格"
  args.add_options "preview" "p" "打印某个风格预览图的路径；给 all 列出全部（风格<TAB>路径）" "VALUE"
  args.add_options "refresh" "r" "按当前风格重设一次（定时器与登录时用，不写状态）"
  args.add_options "ARG" "风格名" "要切换到的壁纸风格"
  args.process "$@"
  # shellcheck disable=SC2155
  declare -n pos=$(args.args)
  local preview_arg
  if args.has "-l" "--list"; then
    wallpaper_list
    return 0
  fi
  if args.has "-c" "--current"; then
    wallpaper_current
    return 0
  fi
  if args.has "-p" "--preview"; then
    preview_arg="$(args.get "-p" "--preview")"
    if [ "$preview_arg" = all ]; then
      wallpaper_previews
    else
      wallpaper_preview "$preview_arg"
    fi
    return 0
  fi
  if args.has "-r" "--refresh"; then
    _wallpaper_refresh_log
    return
  fi
  if [ "${#pos[@]}" -gt 0 ]; then
    wallpaper_switch "${pos[0]}"
    return
  fi
  args.show_help >&2
  return 1
}

# 定时器/登录路径：输出进日志文件，退出码区分「跳过」与「失败」
_wallpaper_refresh_log() {
  local log_file rc=0
  log_file="$(log.path wallpaper)"
  mkdir -p "$(dirname "$log_file")"
  log.trim "$log_file"
  WALLPAPER_QUIET=1 wallpaper_refresh >> "$log_file" 2>&1 || rc=$?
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
