#!/usr/bin/env bash
# shellcheck disable=SC2034  # 工具选择状态由 api/screenshot.sh 读取
# sys/screenshot.sh - 系统截图后端：全屏 / 区域，保存到截图目录（没有 CLI）
# 默认内置 X11 全屏（python3 + libX11，无外部命令）；选区与其它工具通过 screenshot_backend 配置。

import config/engine
import sys/protocol

SCREENSHOT_TOOL=""
SCREENSHOT_CONFIGURED_TOOL=""
SCREENSHOT_FALLBACK=0
SCREENSHOT_INVALID_TOOL=""
_X11_SHOT="$OMAKASE_HOME/lib/sys/x11_screenshot.py"

SCREENSHOT_BACKEND_CANDIDATES=(builtin maim scrot gnome-screenshot xfce4-screenshooter)

_screenshot_backend_available() { # <具体后端；调用方已校验合法性>
  local b="${1:-}"
  [ "$b" = builtin ] && return 0
  [ -n "$b" ] && command -v "$b" > /dev/null 2>&1
}

sys_screenshot_backend() { # resolve [--choices] [value] | doctor
  case "${1:-}" in
    resolve)
      if [ "${2:-}" = --choices ]; then
        sys_backend_choices_emit _screenshot_backend_available "${SCREENSHOT_BACKEND_CANDIDATES[@]}"
        return 0
      fi
      sys_backend_resolve_checked screenshot_backend _screenshot_backend_available "${2:-auto}" "${SCREENSHOT_BACKEND_CANDIDATES[@]}" || return 1
      printf '%s\n' "$_SYS_BACKEND_RESOLVED"
      ;;
    doctor)
      printf 'dep\tsys/screenshot\tnote\tcmd:maim\t截图工具 maim（支持选区）\n'
      printf 'dep\tsys/screenshot\tnote\tcmd:scrot\t截图工具 scrot（支持选区）\n'
      printf 'dep\tsys/screenshot\tnote\tcmd:gnome-screenshot\t截图工具 gnome-screenshot（支持选区）\n'
      printf 'dep\tsys/screenshot\tnote\tcmd:xfce4-screenshooter\t截图工具 xfce4-screenshooter（支持选区）\n'
      sys_backend_doctor_check screenshot_backend _screenshot_backend_available "${SCREENSHOT_BACKEND_CANDIDATES[@]}"
      ;;
    *)
      printf 'sys/screenshot: 未知协议动作：%s\n' "${1:-}" >&2
      return 1
      ;;
  esac
}

screenshot_require_tool() {
  local tool
  omakase_conf_var tool screenshot_backend auto
  SCREENSHOT_CONFIGURED_TOOL="$tool"
  SCREENSHOT_FALLBACK=0
  SCREENSHOT_INVALID_TOOL=""
  sys_backend_is_known "$tool" "${SCREENSHOT_BACKEND_CANDIDATES[@]}" || {
    SCREENSHOT_INVALID_TOOL="$tool"
    return 1
  }
  sys_backend_resolve_select _screenshot_backend_available "$tool" "${SCREENSHOT_BACKEND_CANDIDATES[@]}" || return 1
  SCREENSHOT_TOOL="$_SYS_BACKEND_RESOLVED"
  [ "$tool" = auto ] || [ "$tool" = "$SCREENSHOT_TOOL" ] || SCREENSHOT_FALLBACK=1
}

# 后端统一把 PNG 写到目标文件；maim 原本写 stdout，重定向即可
screenshot_capture() { # <region|full> <输出文件>
  local mode="$1" out="$2"
  case "$SCREENSHOT_TOOL" in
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
      printf '未知的截图工具：%s\n' "$SCREENSHOT_TOOL" >&2
      return 1
      ;;
  esac
}
