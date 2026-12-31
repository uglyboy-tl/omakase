#!/usr/bin/env bash
# shellcheck disable=SC2034  # 结果变量由 ui-wallpaper 与 doctor 读取
# sys/wallpaper.sh - 壁纸后端：按 wallpaper_backend 投递一张图片，不记状态
# 无公开 API 入口；单图投递由 ui-wallpaper --set-image 调用。

import config/engine sys/backend_utils

WALLPAPER_DEFAULT_BACKEND="auto"

# 后端 id 按需读配置（不 fork）；环境变量仅给高级用户直接指定命令
WALLPAPER_BACKEND=""
WALLPAPER_ERROR=""
_WALLPAPER_CMD_RESOLVED=""
_WALLPAPER_ESC=""
_WALLPAPER_DETECTED_PRESET=""
_WALLPAPER_BACKEND_AUTO_DONE=0
_WALLPAPER_BACKEND_AUTO_OK=1
_WALLPAPER_BACKEND_AUTO_RESULT=""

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
WALLPAPER_BACKEND_CANDIDATES=(feh hsetroot nitrogen xwallpaper gnome cinnamon mate xfce kde lxde)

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

_wallpaper_backend_available() { # <预设名>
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

_wallpaper_backend_usable() { # <backend>：静态可用即可
  _wallpaper_backend_available "$1"
}

_wallpaper_backend_cmd() { # <backend> -> _WALLPAPER_CMD_RESOLVED
  case "$1" in
    custom) _WALLPAPER_CMD_RESOLVED="${OMAKASE_WALLPAPER_CMD:-}" ;;
    *) _WALLPAPER_CMD_RESOLVED="${WALLPAPER_PRESETS[$1]:-}" ;;
  esac
}

_wallpaper_backend_pick() { # <configured>；结果写 REPLY
  local configured="${1:-auto}" name b
  if [ "$configured" != auto ] && sys_backend_is_known "$configured" "${WALLPAPER_BACKEND_CANDIDATES[@]}" &&
    _wallpaper_backend_usable "$configured"; then
    REPLY="$configured"
    return 0
  fi
  if [ -n "${OMAKASE_WALLPAPER_CMD:-}" ]; then
    REPLY=custom
    return 0
  fi
  _wallpaper_detect_preset
  name="$_WALLPAPER_DETECTED_PRESET"
  if _wallpaper_backend_usable "$name"; then
    REPLY="$name"
    return 0
  fi
  for b in "${WALLPAPER_BACKEND_CANDIDATES[@]}"; do
    [ "$b" = "$name" ] && continue
    _wallpaper_backend_usable "$b" || continue
    REPLY="$b"
    return 0
  done
  return 1
}

_wallpaper_backend_auto() {
  local configured
  if [ "$_WALLPAPER_BACKEND_AUTO_DONE" = 1 ]; then
    REPLY="$_WALLPAPER_BACKEND_AUTO_RESULT"
    WALLPAPER_BACKEND="$REPLY"
    _wallpaper_backend_cmd "$REPLY"
    return "$_WALLPAPER_BACKEND_AUTO_OK"
  fi
  _WALLPAPER_BACKEND_AUTO_DONE=1
  WALLPAPER_ERROR=""
  omakase_conf_var configured wallpaper_backend "$WALLPAPER_DEFAULT_BACKEND"
  if _wallpaper_backend_pick "$configured"; then
    WALLPAPER_BACKEND="$REPLY"
    _wallpaper_backend_cmd "$WALLPAPER_BACKEND"
    _WALLPAPER_BACKEND_AUTO_RESULT="$REPLY"
    _WALLPAPER_BACKEND_AUTO_OK=0
    return 0
  fi
  WALLPAPER_BACKEND=""
  _WALLPAPER_CMD_RESOLVED=""
  WALLPAPER_ERROR="壁纸后端无可用项：auto 找不到已安装预设"
  _WALLPAPER_BACKEND_AUTO_RESULT=""
  _WALLPAPER_BACKEND_AUTO_OK=1
  return 1
}

sys_wallpaper_backend_available() {
  WALLPAPER_BACKEND=""
  _wallpaper_backend_auto || return 1
  WALLPAPER_BACKEND="$REPLY"
}

sys_wallpaper_backend_choices() {
  sys_backend_choices_emit _wallpaper_backend_available "${WALLPAPER_BACKEND_CANDIDATES[@]}"
}

sys_wallpaper_backend_resolve() { # <value>：结果写 REPLY
  local value="${1:-auto}"
  WALLPAPER_ERROR=""
  if [ -z "$value" ]; then
    WALLPAPER_ERROR="壁纸后端不能为空"
    printf '%s\n' "$WALLPAPER_ERROR" >&2
    return 1
  fi
  if ! sys_backend_is_known "$value" "${WALLPAPER_BACKEND_CANDIDATES[@]}"; then
    WALLPAPER_ERROR="wallpaper_backend 只能是 auto 或预设：${WALLPAPER_BACKEND_CANDIDATES[*]}（收到 $value）"
    printf '%s\n' "$WALLPAPER_ERROR" >&2
    return 1
  fi
  if [ "$value" != auto ] && _wallpaper_backend_usable "$value"; then
    REPLY="$value"
    WALLPAPER_BACKEND="$value"
    _wallpaper_backend_cmd "$value"
    return 0
  fi
  if ! _wallpaper_backend_pick "$value"; then
    WALLPAPER_ERROR="壁纸后端无可用项：auto 找不到已安装预设"
    printf '%s\n' "$WALLPAPER_ERROR" >&2
    return 1
  fi
  WALLPAPER_BACKEND="$REPLY"
  _wallpaper_backend_cmd "$REPLY"
}

_wallpaper_backend_doctor() { # <backend>
  local b="$1" spec="${WALLPAPER_PRESET_SPECS[$1]:-}"
  if [ -z "${WALLPAPER_PRESETS[$b]:-}" ] || [ -z "$spec" ]; then
    printf 'check\tbad\t壁纸后端 %s 未定义\t\n' "$b"
    return 0
  fi
  if ! _wallpaper_backend_available "$b"; then
    printf 'check\tnote\t壁纸后端 %s 不可用（缺命令或当前桌面不匹配）\t安装 %s 或换其它壁纸后端\n' "$b" "${spec#cmd:}"
    return 0
  fi
  printf 'check\tok\t壁纸后端 %s 可用（%s）\t\n' "$b" "${spec#cmd:}"
}

sys_wallpaper_backend_doctor() {
  local b
  for b in "${WALLPAPER_BACKEND_CANDIDATES[@]}"; do
    _wallpaper_backend_doctor "$b"
  done
  return 0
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
  WALLPAPER_ERROR="设壁纸失败：$cmd"
  return 1
}

sys_wallpaper_backend_set() { # <图片路径>：只投递，不记状态；动态/静态壁纸都走这里
  local image="${1:-}"
  WALLPAPER_ERROR=""
  [ -n "$image" ] || {
    WALLPAPER_ERROR="缺少壁纸图片路径"
    return 1
  }
  sys_wallpaper_backend_available || return 1
  [ -f "$image" ] || {
    WALLPAPER_ERROR="壁纸图片不存在：$image"
    return 1
  }
  _wallpaper_run "$_WALLPAPER_CMD_RESOLVED" "$image"
}
