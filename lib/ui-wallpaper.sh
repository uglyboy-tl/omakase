#!/usr/bin/env bash
# ui-wallpaper.sh - 壁纸：列出 / 当前 / 预览 / 套用 / 按时段刷新

import core/args core/path config api/notify log

WALLPAPER_DEFAULT_CMD="@auto"

# 图源 / 后端命令按需读配置（不 fork）；状态文件同进程求值。环境变量优先。
path.state_dir WALLPAPER_STATE_DIR
path.config_dir WALLPAPER_CONFIG_DIR
WALLPAPER_DIR="${WALLPAPER_DIR:-}"
WALLPAPER_USER_DIR="${WALLPAPER_USER_DIR:-$WALLPAPER_CONFIG_DIR/wallpaper}"
WALLPAPER_USER_DIR="${WALLPAPER_USER_DIR%/}"
WALLPAPER_CMD="${WALLPAPER_CMD:-}"
WALLPAPER_STATE_FILE="${WALLPAPER_STATE_FILE:-$WALLPAPER_STATE_DIR/wallpaper/current}"

# 内部结果用变量回传，不用 $( )：这些函数在每次换图时都会走，省一个子 shell 是一个
_WALLPAPER_STYLE_DIR=""
_WALLPAPER_IMAGE=""
_WALLPAPER_ESC=""
_WALLPAPER_CMD_RESOLVED=""
_WALLPAPER_BACKEND=""
_WALLPAPER_CURRENT=""

# 后端预设：配置里写 @名字 就等于写完整命令。带 {img} 的地方自己加引号（替换时原样代入）
declare -gA WALLPAPER_PRESETS=(
  [feh]='feh --bg-fill "{img}"'
  [hsetroot]='hsetroot -fill "{img}"'
  [nitrogen]='nitrogen --set-zoom-fill --save "{img}"'
  [xwallpaper]='xwallpaper --zoom "{img}"'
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
  [ -n "$WALLPAPER_CMD" ] || omakase_conf_var WALLPAPER_CMD wallpaper_command "$WALLPAPER_DEFAULT_CMD"
}

# @auto 用哪套壁纸体系：先看实际在跑的桌面进程（一次 pgrep）；进程都不匹配才看环境变量
# （只认单一已知 DE，不吃 `GNOME:bspwm` 这类混合值）；都不认识回落 feh
_wallpaper_detect_preset() {
  local procs val
  procs="$(pgrep -l -x 'gnome-shell|plasmashell|xfce4-session|cinnamon|mate-session|lxsession' 2> /dev/null || true)"
  case "$procs" in
    *gnome-shell*)
      printf 'gnome'; return 0
      ;;
    *plasmashell*)
      printf 'kde'; return 0
      ;;
    *xfce4-session*)
      printf 'xfce'; return 0
      ;;
    *cinnamon*)
      printf 'cinnamon'; return 0
      ;;
    *mate-session*)
      printf 'mate'; return 0
      ;;
    *lxsession*)
      printf 'lxde'; return 0
      ;;
  esac
  for val in "${XDG_CURRENT_DESKTOP:-}" "${XDG_SESSION_DESKTOP:-}" "${DESKTOP_SESSION:-}"; do
    case "${val,,}" in
      gnome)
        printf 'gnome'; return 0
        ;;
      kde | kde-plasma | plasma)
        printf 'kde'; return 0
        ;;
      xfce | xfce4)
        printf 'xfce'; return 0
        ;;
      cinnamon | x-cinnamon)
        printf 'cinnamon'; return 0
        ;;
      mate)
        printf 'mate'; return 0
        ;;
      lxde | lxde-qt)
        printf 'lxde'; return 0
        ;;
    esac
  done
  printf 'feh'
}

# 风格名 -> 目录。顺带挡住 ../ 之类的越界名；图片是否齐全归 doctor，不在运行路径查
_wallpaper_style_dir() { # <风格>
  local style="${1:-}" dir
  _WALLPAPER_STYLE_DIR=""
  case "$style" in '' | */* | *..*) return 1 ;; esac
  _wallpaper_config
  # 用户目录同名整只覆盖仓库内置风格
  for dir in "$WALLPAPER_USER_DIR/$style" "$WALLPAPER_DIR/$style"; do
    [ -d "$dir" ] || continue
    _WALLPAPER_STYLE_DIR="$dir"
    return 0
  done
  return 1
}

# 风格目录里某个小时的那张图（jpg/png 任取其一）；缺这个小时就往前找、回绕，
# 只要目录里有图就一定能取到（自定义风格允许不完整）
_wallpaper_image() { # <风格目录> <小时>
  local offset h ext
  _WALLPAPER_IMAGE=""
  for ((offset = 0; offset < 24; offset++)); do
    h=$(((10#$2 - offset + 24) % 24))
    for ext in jpg png; do
      if [ -f "$1/$h.$ext" ]; then
        _WALLPAPER_IMAGE="$1/$h.$ext"
        return 0
      fi
    done
  done
  return 1
}

_wallpaper_dir_names() { # <根目录>
  [ -d "$1" ] || return 0
  find "$1" -maxdepth 1 -mindepth 1 -type d -printf '%f\n'
}

# 菜单候选：@auto/@none + 本机依赖齐全的预设（依赖在 ui-wallpaper.requires.conf 声明）
wallpaper_command_choices() {
  import requires
  local owner spec name desktop row
  local -a cols=()
  desktop="$(_wallpaper_detect_preset)"
  printf '%s\n' @auto @none
  while IFS= read -r row; do
    IFS=$'\t' read -r -a cols <<< "$row"
    owner="${cols[0]:-}"
    spec="${cols[2]:-}"
    case "$owner" in wallpaper/*) ;; *) continue ;; esac
    name="${owner#wallpaper/}"
    [ -n "${WALLPAPER_PRESETS[$name]:-}" ] || continue
    case "$name" in
      gnome | cinnamon | mate | xfce | kde | lxde)
        [ "$name" = "$desktop" ] || continue
        ;;
    esac
    requires_spec_present "$spec" || continue
    printf '@%s\n' "$name"
  done < <(requires_rows "$OMAKASE_HOME/lib/ui-wallpaper.requires.conf")
}

# 仓库内置 + 用户目录合并；同名只列一次（谁生效由 _wallpaper_style_dir 决定）
wallpaper_list() {
  _wallpaper_config
  {
    _wallpaper_dir_names "$WALLPAPER_DIR"
    _wallpaper_dir_names "$WALLPAPER_USER_DIR"
  } | sort -u
}

# 默认风格：优先内置目录里按名字排第一个；内置为空时才退到合并列表（含用户风格）；有没有图归 doctor
wallpaper_default_style() {
  local style
  _wallpaper_config
  IFS= read -r style < <(_wallpaper_dir_names "$WALLPAPER_DIR" | sort) || style=""
  if [ -z "$style" ]; then
    IFS= read -r style < <(wallpaper_list) || return 1
  fi
  [ -n "$style" ] || return 1
  printf '%s\n' "$style"
}

# 报错：定时器里不能弹桌面通知（配置坏了会每小时打扰一次），只写 stderr 进日志
_wallpaper_error() {
  if [ "${WALLPAPER_QUIET:-0}" = 1 ]; then
    printf '%s\n' "$*" >&2
  else
    notify_error "$*"
  fi
}

# 解析 wallpaper_command：结果写 _WALLPAPER_BACKEND（预设名 | custom | none）与 _WALLPAPER_CMD_RESOLVED
_wallpaper_backend_cmd() {
  local raw="$WALLPAPER_CMD" name
  _WALLPAPER_BACKEND=""
  _WALLPAPER_CMD_RESOLVED=""
  case "$raw" in
    @none)
      _WALLPAPER_BACKEND=none
      return 0
      ;;
    @auto)
      name="$(_wallpaper_detect_preset)"
      _WALLPAPER_BACKEND="$name"
      _WALLPAPER_CMD_RESOLVED="${WALLPAPER_PRESETS["$name"]}"
      return 0
      ;;
    @*)
      name="${raw#@}"
      _WALLPAPER_CMD_RESOLVED="${WALLPAPER_PRESETS["$name"]:-}"
      if [ -n "$_WALLPAPER_CMD_RESOLVED" ]; then
        _WALLPAPER_BACKEND="$name"
        return 0
      fi
      _wallpaper_error "未知的壁纸预设：@$name（可选：${!WALLPAPER_PRESETS[*]}）"
      return 1
      ;;
    *)
      _WALLPAPER_BACKEND=custom
      _WALLPAPER_CMD_RESOLVED="$raw"
      return 0
      ;;
  esac
}

# 解析结果（给 doctor 看当前投递适配器）；失败不弹通知
wallpaper_backend_name() {
  local quiet="${WALLPAPER_QUIET:-}" rc=0
  _wallpaper_config
  WALLPAPER_QUIET=1
  _wallpaper_backend_cmd || rc=$?
  WALLPAPER_QUIET="$quiet"
  [ "$rc" = 0 ] || return "$rc"
  printf '%s\n' "$_WALLPAPER_BACKEND"
}

# 该适配器是否设 X 根窗口背景（feh 系）；gsettings / Plasma 等不吃根窗口
wallpaper_backend_uses_root() { # <适配器名>
  case "${1:-}" in
    feh | hsetroot | nitrogen | xwallpaper | custom) return 0 ;;
    *) return 1 ;;
  esac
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

# 当前风格读进 _WALLPAPER_CURRENT（不 fork，也不读配置：读状态文件不需要）
_wallpaper_read_current() {
  _WALLPAPER_CURRENT=""
  [ -f "$WALLPAPER_STATE_FILE" ] || return 0
  IFS= read -r _WALLPAPER_CURRENT < "$WALLPAPER_STATE_FILE" || true
}

wallpaper_current() {
  _wallpaper_read_current
  [ -n "$_WALLPAPER_CURRENT" ] && printf '%s\n' "$_WALLPAPER_CURRENT"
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

wallpaper_preview() { # <风格>：预览缩略图（固定按 12 点取，缺则回退）
  _wallpaper_style_dir "${1:-}" || return 0
  _wallpaper_image "$_WALLPAPER_STYLE_DIR" 12 || return 0
  printf '%s' "$_WALLPAPER_IMAGE"
}

# 用已解析的 _WALLPAPER_STYLE_DIR 设当前时段那张图（不写状态）
_wallpaper_apply_current_hour() {
  local hour
  hour="$(date +%-H)"
  _wallpaper_image "$_WALLPAPER_STYLE_DIR" "$hour" || {
    _wallpaper_error "壁纸风格里没有图片（需要 0.jpg…23.jpg）"
    return 1
  }
  _wallpaper_backend_cmd || return 1
  [ "$_WALLPAPER_BACKEND" = none ] && return 0
  _wallpaper_run "$_WALLPAPER_CMD_RESOLVED" "$_WALLPAPER_IMAGE"
}

wallpaper_set_image() { # <风格>：按当前时段设图，不写状态
  local style="${1:-}"
  _wallpaper_style_dir "$style" || {
    _wallpaper_error "壁纸风格 '$style' 不存在"
    return 1
  }
  _wallpaper_apply_current_hour
}

wallpaper_apply() { # <风格>：设图并记下风格
  wallpaper_set_image "${1:-}" || return 1
  wallpaper_save "${1:-}"
}

wallpaper_switch() { # <风格>：套用并通知
  wallpaper_apply "${1:-}" || return 1
  if [ "$_WALLPAPER_BACKEND" = none ]; then
    notify "已记录壁纸风格: $1（@none 不投递）"
  else
    notify "已切换壁纸风格: $1"
  fi
}

wallpaper_refresh() {
  local style def
  _wallpaper_read_current
  style="$_WALLPAPER_CURRENT"
  if [ -z "$style" ]; then
    printf 'wallpaper_refresh: 没有记录风格，跳过（先跑一次 `omakase ui-wallpaper`）\n' >&2
    return 2
  fi
  _wallpaper_config
  if [ "$WALLPAPER_CMD" = "@none" ]; then
    printf 'wallpaper_refresh: wallpaper_command=@none，跳过\n' >&2
    return 2
  fi
  if ! _wallpaper_style_dir "$style"; then
    def="$(wallpaper_default_style)" || {
      _wallpaper_error "当前风格 '$style' 不存在，也找不到内置默认风格"
      return 1
    }
    printf 'wallpaper_refresh: 当前风格 %s 不存在，改用默认风格 %s\n' "$style" "$def" >&2
    _wallpaper_style_dir "$def" || return 1
  fi
  _wallpaper_apply_current_hour
}

# 给屏保当默认图集：当前（或默认）风格的图源目录
wallpaper_source_dir() {
  _wallpaper_read_current
  if [ -n "$_WALLPAPER_CURRENT" ] && _wallpaper_style_dir "$_WALLPAPER_CURRENT"; then
    printf '%s\n' "$_WALLPAPER_STYLE_DIR"
    return 0
  fi
  local style
  style="$(wallpaper_default_style)" || return 1
  _wallpaper_style_dir "$style" || return 1
  printf '%s\n' "$_WALLPAPER_STYLE_DIR"
}

# 一次进程返回全部「风格<TAB>预览图」（用户目录与 _wallpaper_style_dir 同序优先）
wallpaper_previews() {
  local style dir
  _wallpaper_config
  while IFS= read -r style; do
    dir="$WALLPAPER_USER_DIR/$style"
    [ -d "$dir" ] || dir="$WALLPAPER_DIR/$style"
    _wallpaper_image "$dir" 12 || continue
    printf '%s\t%s\n' "$style" "$_WALLPAPER_IMAGE"
  done < <(wallpaper_list)
}

wallpaper_cli() {
  args.init "换壁纸：--list 列风格、--current 看当前、给风格名直接换"
  args.add_options "list" "l" "列出风格，一行一个"
  args.add_options "current" "c" "打印当前风格"
  args.add_options "source" "" "打印当前（或默认）风格的图源目录（屏保默认图集用）"
  args.add_options "preview" "p" "打印某个风格预览图的路径；给 all 列出全部（风格<TAB>路径）" "VALUE"
  args.add_options "refresh" "r" "按当前风格重设一次（定时器与登录时用，不写状态）"
  args.add_options "choices" "" "列出 wallpaper_command 可选后端（一行一个）"
  args.add_options "ARG" "风格名" "要切换到的壁纸风格"
  args.process "$@"
  local _args_name
  args.args _args_name
  declare -n pos="$_args_name"
  local preview_arg=""
  if args.has "--choices"; then
    wallpaper_command_choices
    return 0
  fi
  if args.has "-l" "--list"; then
    wallpaper_list
    return 0
  fi
  if args.has "-c" "--current"; then
    wallpaper_current
    return 0
  fi
  if args.has "--source"; then
    wallpaper_source_dir || return 1
    return 0
  fi
  if args.has "-p" "--preview"; then
    args.get.into preview_arg "-p" "--preview"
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
