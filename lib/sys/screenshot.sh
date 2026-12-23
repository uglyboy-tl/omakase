#!/usr/bin/env bash
# shellcheck disable=SC2034  # 结果变量由 api/screenshot.sh 读取
# sys/screenshot.sh - 系统截图后端：全屏 / 区域，保存到截图目录（没有 CLI）
# builtin 是最后兜底的 X11 全屏方案（python3 + libX11，无外部命令）；其它工具与选区通过 screenshot_backend 配置。

import config/engine
import sys/backend_utils

_X11_SHOT="$OMAKASE_HOME/lib/sys/x11_screenshot.py"

SCREENSHOT_BACKEND_CANDIDATES=(maim scrot gnome-screenshot xfce4-screenshooter builtin)

SCREENSHOT_TOOL=""
SCREENSHOT_CONFIGURED_TOOL=""
SCREENSHOT_FALLBACK=0
SCREENSHOT_NOTE=""
SCREENSHOT_ERROR=""

_screenshot_backend_available() { # <具体后端>
  local backend="${1:-}"
  [ "$backend" = builtin ] && return 0
  [ -n "$backend" ] && command -v "$backend" > /dev/null 2>&1
}

_screenshot_backend_auto() {
  local configured b configured_candidate="" first=1
  omakase_conf_var configured screenshot_backend auto
  if [ "$configured" != auto ] && sys_backend_is_known "$configured" "${SCREENSHOT_BACKEND_CANDIDATES[@]}"; then
    configured_candidate="$configured"
  fi
  # builtin 在候选末尾且恒可用，循环必然选中并返回
  for b in ${configured_candidate:+"$configured_candidate"} "${SCREENSHOT_BACKEND_CANDIDATES[@]}"; do
    if [ "$first" = 1 ]; then
      first=0
    elif [ "$b" = "$configured_candidate" ]; then
      continue
    fi
    _screenshot_backend_available "$b" || continue
    REPLY="$b"
    SCREENSHOT_TOOL="$b"
    SCREENSHOT_CONFIGURED_TOOL="$configured"
    SCREENSHOT_FALLBACK=0
    [ "$configured" != auto ] && [ "$configured" != "$b" ] && SCREENSHOT_FALLBACK=1
    return 0
  done
}

sys_screenshot_backend_available() {
  return 0 # builtin 恒可用，具体后端在执行动作前由 _auto 选择
}

sys_screenshot_backend_choices() {
  sys_backend_choices_emit _screenshot_backend_available "${SCREENSHOT_BACKEND_CANDIDATES[@]}"
}

sys_screenshot_backend_resolve() { # <value>：结果写 REPLY
  local value="${1:-auto}"
  sys_backend_resolve_checked screenshot_backend _screenshot_backend_available "$value" "${SCREENSHOT_BACKEND_CANDIDATES[@]}" || return 1
  REPLY="$_SYS_BACKEND_RESOLVED"
}

_screenshot_backend_doctor() { # <backend>：单个后端深度探活，输出 check 行
  local backend="$1"
  case "$backend" in
    builtin)
      if [ -n "${DISPLAY:-}" ] && [ -f "$_X11_SHOT" ]; then
        printf 'check\tok\t内置截图可用（X11 + python3）\t\n'
      else
        printf 'check\tnote\t内置截图需要 DISPLAY 与 x11_screenshot.py\t确认当前在 X11 会话中\n'
      fi
      ;;
    *)
      printf 'check\tok\t截图工具 %s 已安装\t\n' "$backend"
      ;;
  esac
}

sys_screenshot_backend_doctor() {
  local b
  while IFS= read -r b; do
    [ -n "$b" ] || continue
    _screenshot_backend_doctor "$b"
  done < <(sys_screenshot_backend_choices)
  sys_backend_config_doctor screenshot_backend screenshot _screenshot_backend_available "${SCREENSHOT_BACKEND_CANDIDATES[@]}"
}

# 后端统一把 PNG 写到目标文件；maim 原本写 stdout，重定向即可
sys_screenshot_backend_capture() { # <region|full> <输出文件>
  local requested_mode="$1" mode="$1" out="$2" tool rc=0
  SCREENSHOT_NOTE=""
  SCREENSHOT_ERROR=""
  _screenshot_backend_auto
  tool="$SCREENSHOT_TOOL"
  if [ "$mode" = region ] && [ "$tool" = builtin ]; then
    mode=full
    if [ "$SCREENSHOT_FALLBACK" = 1 ]; then
      SCREENSHOT_NOTE="screenshot_backend=$SCREENSHOT_CONFIGURED_TOOL 当前不可用，已回退 $tool（内置方案不支持区域截图）"
    else
      SCREENSHOT_NOTE="内置方案不支持区域截图，已改为全屏"
    fi
  fi
  case "$tool" in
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
      SCREENSHOT_ERROR="未知的截图工具：$tool"
      return 1
      ;;
  esac || rc=$?
  if [ "$rc" != 0 ]; then
    if [ "$tool" = builtin ]; then
      SCREENSHOT_ERROR="截图失败：内置 X11 截图不可用（显示未连接或像素格式不支持）；可改 screenshot_backend=maim 等"
      return 1
    fi
    if [ "$requested_mode" = region ]; then
      rm -f "$out" # 选区工具按 Esc 取消：不算错误
      return 0
    fi
    SCREENSHOT_ERROR="截图失败：$tool 执行失败"
    return 1
  fi
}
