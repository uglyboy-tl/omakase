#!/usr/bin/env bash
# sys/wallpaper.sh - 壁纸后端：按 wallpaper_backend 投递一张图片，不记状态
# 无公开 API 入口，命令 `sys-wallpaper` 的 CLI 也在这里。

import core/args core/path config/engine sys/protocol

WALLPAPER_DEFAULT_BACKEND="auto"

# 后端 id 按需读配置（不 fork）；环境变量仅给高级用户直接指定命令
_WALLPAPER_BACKEND=""
_WALLPAPER_CMD_RESOLVED=""
_WALLPAPER_ESC=""
_WALLPAPER_DETECTED_PRESET=""

# 后端预设：配置里写预设名就等于写完整命令。带 {img} 的地方自己加引号（替换时原样代入）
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

declare -gA WALLPAPER_PRESET_SPECS=(
  [feh]='cmd:feh'
  [hsetroot]='cmd:hsetroot'
  [nitrogen]='cmd:nitrogen'
  [xwallpaper]='cmd:xwallpaper'
  [gnome]='cmd:gsettings'
  [cinnamon]='cmd:gsettings'
  [mate]='cmd:gsettings'
  [xfce]='cmd:xfconf-query'
  [kde]='cmd:qdbus|qdbus6'
  [lxde]='cmd:pcmanfm|pcmanfm-qt'
)
WALLPAPER_PRESET_ORDER=(feh hsetroot nitrogen xwallpaper gnome cinnamon mate xfce kde lxde)

# 检测当前桌面预设；结果缓存在 _WALLPAPER_DETECTED_PRESET（不 echo，避免子 shell）
_wallpaper_detect_preset() {
  [ -n "$_WALLPAPER_DETECTED_PRESET" ] && return 0
  local procs val result=feh
  procs="$(pgrep -l -x 'gnome-shell|plasmashell|xfce4-session|cinnamon|mate-session|lxsession' 2> /dev/null || true)"
  case "$procs" in
    *gnome-shell*) result=gnome ;;
    *plasmashell*) result=kde ;;
    *xfce4-session*) result=xfce ;;
    *cinnamon*) result=cinnamon ;;
    *mate-session*) result=mate ;;
    *lxsession*) result=lxde ;;
    *) result="" ;;
  esac
  if [ -z "$result" ]; then
    for val in "${XDG_CURRENT_DESKTOP:-}" "${XDG_SESSION_DESKTOP:-}" "${DESKTOP_SESSION:-}"; do
      case "${val,,}" in
        gnome)
          result=gnome; break
          ;;
        kde | kde-plasma | plasma)
          result=kde; break
          ;;
        xfce | xfce4)
          result=xfce; break
          ;;
        cinnamon | x-cinnamon)
          result=cinnamon; break
          ;;
        mate)
          result=mate; break
          ;;
        lxde | lxde-qt)
          result=lxde; break
          ;;
      esac
    done
    [ -n "$result" ] || result=feh
  fi
  _WALLPAPER_DETECTED_PRESET="$result"
}

_wallpaper_command_available() { # <命令|备选...>
  local commands="${1:-}" candidate
  local -a candidates=()
  IFS='|' read -r -a candidates <<< "$commands"
  for candidate in "${candidates[@]}"; do
    command -v "$candidate" > /dev/null 2>&1 && return 0
  done
  return 1
}

_wallpaper_preset_available() { # <预设名>
  local name="${1:-}" spec
  [ -n "${WALLPAPER_PRESETS[$name]:-}" ] || return 1
  case "$name" in
    gnome | cinnamon | mate | xfce | kde | lxde)
      _wallpaper_detect_preset
      [ "$name" = "$_WALLPAPER_DETECTED_PRESET" ] || return 1
      ;;
  esac
  spec="${WALLPAPER_PRESET_SPECS[$name]:-}"
  [ -n "$spec" ] || return 1
  _wallpaper_command_available "${spec#cmd:}"
}

# 结果写 _WALLPAPER_BACKEND / _WALLPAPER_CMD_RESOLVED；指定预设不可用时回退 auto
_wallpaper_backend_resolve() { # <配置值>
  local value="${1:-auto}" name b
  _WALLPAPER_BACKEND=""
  _WALLPAPER_CMD_RESOLVED=""
  if [ "$value" != auto ] && [ -n "${WALLPAPER_PRESETS[$value]:-}" ] && _wallpaper_preset_available "$value"; then
    _WALLPAPER_BACKEND="$value"
    _WALLPAPER_CMD_RESOLVED="${WALLPAPER_PRESETS[$value]}"
    return 0
  fi
  if [ -n "${OMAKASE_WALLPAPER_CMD:-}" ]; then
    _WALLPAPER_BACKEND=custom
    _WALLPAPER_CMD_RESOLVED="$OMAKASE_WALLPAPER_CMD"
    return 0
  fi
  _wallpaper_detect_preset
  name="$_WALLPAPER_DETECTED_PRESET"
  if _wallpaper_preset_available "$name"; then
    _WALLPAPER_BACKEND="$name"
    _WALLPAPER_CMD_RESOLVED="${WALLPAPER_PRESETS[$name]}"
    return 0
  fi
  for b in "${WALLPAPER_PRESET_ORDER[@]}"; do
    [ "$b" = "$name" ] && continue
    _wallpaper_preset_available "$b" || continue
    _WALLPAPER_BACKEND="$b"
    _WALLPAPER_CMD_RESOLVED="${WALLPAPER_PRESETS[$b]}"
    return 0
  done
  return 1
}

sys_wallpaper_backend() { # resolve [--choices] [value] | doctor
  local value="${2:-}" name configured resolved
  case "${1:-}" in
    resolve)
      if [ "$value" = --choices ]; then
        sys_backend_choices_emit _wallpaper_preset_available "${WALLPAPER_PRESET_ORDER[@]}"
        return 0
      fi
      value="${2:-auto}"
      [ -n "$value" ] || {
        _wallpaper_error "壁纸后端不能为空"
        return 1
      }
      sys_backend_is_known "$value" "${WALLPAPER_PRESET_ORDER[@]}" || {
        _wallpaper_error "wallpaper_backend 只能是 auto 或预设：${WALLPAPER_PRESET_ORDER[*]}（收到 $value）"
        return 1
      }
      _wallpaper_backend_resolve "$value" || {
        _wallpaper_error "壁纸后端无可用项：auto 找不到已安装预设"
        return 1
      }
      printf '%s\n' "$_WALLPAPER_BACKEND"
      ;;
    doctor)
      for name in "${WALLPAPER_PRESET_ORDER[@]}"; do
        printf 'dep\twallpaper/%s\tnote\t%s\t壁纸预设 %s\n' "$name" "${WALLPAPER_PRESET_SPECS[$name]}" "$name"
      done
      omakase_conf_var configured wallpaper_backend auto
      if ! sys_backend_is_known "$configured" "${WALLPAPER_PRESET_ORDER[@]}"; then
        printf 'check\tbad\twallpaper_backend 只能是 auto 或预设：%s（收到 %s）\t改成可用值（omakase backend wallpaper 查看）\n' \
          "${WALLPAPER_PRESET_ORDER[*]}" "$configured"
      elif ! _wallpaper_backend_resolve "$configured"; then
        printf 'check\tbad\twallpaper_backend 无可用后端：%s\t安装缺失命令或调整配置（omakase backend wallpaper 查看）\n' \
          "${WALLPAPER_PRESET_ORDER[*]}"
      else
        resolved="$_WALLPAPER_BACKEND"
        if [ "$configured" != auto ] && [ "$resolved" != "$configured" ]; then
          printf 'check\tnote\twallpaper_backend=%s 当前不可用，运行时回退 %s\t安装缺失命令或恢复默认 auto（omakase backend wallpaper 查看）\n' \
            "$configured" "$resolved"
        fi
      fi
      ;;
    *)
      _wallpaper_error "sys/wallpaper: 未知协议动作：${1:-}"
      return 1
      ;;
  esac
}

_wallpaper_error() {
  printf '%s\n' "$*" >&2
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

# <图片路径>：只投递，不记状态；动态/静态壁纸都走这个接口
wallpaper_apply_image() {
  local image="${1:-}" configured
  [ -n "$image" ] || {
    _wallpaper_error "缺少壁纸图片路径"
    return 1
  }
  omakase_conf_var configured wallpaper_backend "$WALLPAPER_DEFAULT_BACKEND"
  sys_backend_is_known "$configured" "${WALLPAPER_PRESET_ORDER[@]}" || {
    _wallpaper_error "wallpaper_backend 只能是 auto 或预设：${WALLPAPER_PRESET_ORDER[*]}（收到 $configured）"
    return 1
  }
  _wallpaper_backend_resolve "$configured" || {
    _wallpaper_error "壁纸后端无可用项（auto 找不到已安装预设）"
    return 1
  }
  [ -f "$image" ] || {
    _wallpaper_error "壁纸图片不存在：$image"
    return 1
  }
  _wallpaper_run "$_WALLPAPER_CMD_RESOLVED" "$image"
}

sys_wallpaper_cli() {
  args.init "壁纸后端：按 wallpaper_backend 投递一张图片（不记状态）"
  args.add_options "ARG" "图片路径" "要设置的壁纸图片"
  args.process "$@"
  local _args_name
  args.args _args_name
  declare -n pos="$_args_name"
  if [ "${#pos[@]}" -eq 1 ]; then
    wallpaper_apply_image "${pos[0]}"
    return
  fi
  if [ "${#pos[@]}" -gt 1 ]; then
    printf 'sys-wallpaper：只接受一张图片路径\n' >&2
    return 1
  fi
  args.show_help >&2
  return 1
}
