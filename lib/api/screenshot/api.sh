#!/usr/bin/env bash
# api/screenshot/api.sh - 截图：全屏 / 区域，保存到截图目录
# 默认内置 X11 全屏（python3 + libX11，无外部命令）；选区与其它工具通过 screenshot_tool 配置

import core/args config api/notify plugin/alias

_SCREENSHOT_TOOL=""
_SCREENSHOT_CONFIGURED_TOOL=""
_SCREENSHOT_FALLBACK=0
_X11_SHOT="$OMAKASE_HOME/lib/api/screenshot/x11_screenshot.py"

# 可选后端；doctor 用它校验 screenshot_tool，增删工具只改这里
screenshot_tool_names() { printf '%s\n' builtin maim scrot gnome-screenshot xfce4-screenshooter; }

# 菜单可选值：只列当前可用的后端（builtin 始终可用）
screenshot_tool_choices() {
  local tool
  while IFS= read -r tool; do
    [ "$tool" = builtin ] || command -v "$tool" > /dev/null 2>&1 || continue
    printf '%s\n' "$tool"
  done < <(screenshot_tool_names)
}

screenshot_require_tool() {
  local tool
  omakase_conf_var tool screenshot_tool builtin
  _SCREENSHOT_CONFIGURED_TOOL="$tool"
  _SCREENSHOT_FALLBACK=0
  case "$tool" in
    builtin)
      _SCREENSHOT_TOOL=builtin
      ;;
    maim | scrot | gnome-screenshot | xfce4-screenshooter)
      if command -v "$tool" > /dev/null 2>&1; then
        _SCREENSHOT_TOOL="$tool"
      else
        _SCREENSHOT_TOOL=builtin
        _SCREENSHOT_FALLBACK=1
      fi
      ;;
    *)
      notify_error "screenshot_tool 未知：$tool（可选：$(screenshot_tool_names | tr '\n' ' ' | sed 's/ $//')）"
      return 1
      ;;
  esac
}

screenshot_save_dir() {
  local dir
  omakase_conf_var dir screenshot_dir
  [ -n "$dir" ] || dir="${XDG_PICTURES_DIR:-$HOME/Pictures}/Screenshots"
  printf '%s\n' "$dir"
}

# 后端统一把 PNG 写到目标文件；maim 原本写 stdout，重定向即可
_screenshot_capture() { # <region|full> <输出文件>
  local mode="$1" out="$2"
  case "$_SCREENSHOT_TOOL" in
    builtin)
      python3 "$_X11_SHOT" "$out"
      ;;
    maim)
      if [ "$mode" = region ]; then maim -s > "$out"; else maim > "$out"; fi
      ;;
    scrot)
      if [ "$mode" = region ]; then scrot -s -o "$out" > /dev/null; else scrot -o "$out" > /dev/null; fi
      ;;
    gnome-screenshot)
      if [ "$mode" = region ]; then
        gnome-screenshot -a -f "$out" > /dev/null
      else
        gnome-screenshot -f "$out" > /dev/null
      fi
      ;;
    xfce4-screenshooter)
      if [ "$mode" = region ]; then
        xfce4-screenshooter -r -s "$out" > /dev/null
      else
        xfce4-screenshooter -f -s "$out" > /dev/null
      fi
      ;;
    *)
      notify_error "未知的截图工具：$_SCREENSHOT_TOOL"
      return 1
      ;;
  esac
}

screenshot_run() { # <region|full>
  local mode="$1" dir file capture_mode="$1" note=""
  screenshot_require_tool || return 1

  if [ "$mode" = region ] && [ "$_SCREENSHOT_TOOL" = builtin ]; then
    capture_mode=full
    if [ "$_SCREENSHOT_FALLBACK" = 1 ]; then
      note="screenshot_tool=$_SCREENSHOT_CONFIGURED_TOOL 未安装，使用内置全屏（内置方案不支持区域截图）"
    else
      note="内置方案不支持区域截图，已改为全屏"
    fi
  fi

  dir="$(screenshot_save_dir)"
  mkdir -p "$dir" || return 1
  file="$dir/$(date '+%Y-%m-%d_%H%M%S').png"
  if ! _screenshot_capture "$capture_mode" "$file"; then
    rm -f "$file"
    if [ "$_SCREENSHOT_TOOL" = builtin ]; then
      notify_error "截图失败：内置 X11 截图不可用（显示未连接或像素格式不支持）；可改 screenshot_tool=maim 等"
      return 1
    fi
    return 0 # 用户按 Esc 取消：不算错误
  fi
  if [ ! -s "$file" ]; then
    rm -f "$file"
    return 0
  fi
  notify "${note:+$note; }截图已保存: $(basename "$file")"
}

screenshot_cli() {
  plugin_alias_exec screenshot "$@" && return 0
  args.init "截图：full（默认，全屏保存）| region（区域保存，需要配置支持选区的 screenshot_tool）"
  args.add_options "choices" "" "列出 screenshot_tool 的可选后端（一行一个）"
  args.add_options "ARG" "模式" "full（默认）| region"
  args.process "$@"
  local _args_name
  args.args _args_name
  declare -n pos="$_args_name"
  if args.has "--choices"; then
    screenshot_tool_choices
    return 0
  fi
  case "${pos[0]:-full}" in
    full | region) screenshot_run "${pos[0]:-full}" ;;
    *)
      printf '未知模式：%s（full | region）\n' "${pos[0]}" >&2
      return 1
      ;;
  esac
}
