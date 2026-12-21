#!/usr/bin/env bash
# api/screenshot.sh - screenshot 的功能包装与 CLI：公开入口保留插件 alias 接管，后端在 sys/screenshot

import core/args
import config/engine
import plugin/alias
import api/notify
import sys/screenshot

screenshot_save_dir() {
  local dir
  omakase_conf_var dir screenshot_dir
  [ -n "$dir" ] || dir="${XDG_PICTURES_DIR:-$HOME/Pictures}/Screenshots"
  printf '%s\n' "$dir"
}

screenshot_run() { # <region|full>
  local mode="$1" dir file capture_mode="$1" note=""
  if ! screenshot_require_tool; then
    if [ -n "${SCREENSHOT_INVALID_TOOL:-}" ]; then
      notify_error "screenshot_backend 未知：$SCREENSHOT_INVALID_TOOL（可选：auto ${SCREENSHOT_BACKEND_CANDIDATES[*]}）"
    fi
    return 1
  fi

  if [ "$mode" = region ] && [ "$SCREENSHOT_TOOL" = builtin ]; then
    capture_mode=full
    if [ "$SCREENSHOT_FALLBACK" = 1 ]; then
      note="screenshot_backend=$SCREENSHOT_CONFIGURED_TOOL 当前不可用，已回退 $SCREENSHOT_TOOL（内置方案不支持区域截图）"
    else
      note="内置方案不支持区域截图，已改为全屏"
    fi
  fi

  dir="$(screenshot_save_dir)"
  mkdir -p "$dir" || return 1
  file="$dir/$(date '+%Y-%m-%d_%H%M%S').png"
  if ! screenshot_capture "$capture_mode" "$file"; then
    rm -f "$file"
    if [ "$SCREENSHOT_TOOL" = builtin ]; then
      notify_error "截图失败：内置 X11 截图不可用（显示未连接或像素格式不支持）；可改 screenshot_backend=maim 等"
      return 1
    fi
    [ "$capture_mode" = region ] && return 0 # 选区工具按 Esc 取消：不算错误
    notify_error "截图失败：$SCREENSHOT_TOOL 执行失败"
    return 1
  fi
  if [ ! -s "$file" ]; then
    rm -f "$file"
    return 0
  fi
  notify "${note:+$note; }截图已保存: $(basename "$file")"
}

screenshot_cli() {
  plugin_alias_exec screenshot "$@" && return 0
  args.init "截图：full（默认，全屏保存）| region（区域保存，需要配置支持选区的 screenshot_backend）"
  args.add_options "ARG" "模式" "full（默认）| region"
  args.process "$@"
  local _args_name
  args.args _args_name
  declare -n pos="$_args_name"
  case "${pos[0]:-full}" in
    full | region) screenshot_run "${pos[0]:-full}" ;;
    *)
      printf '未知模式：%s（full | region）\n' "${pos[0]}" >&2
      return 1
      ;;
  esac
}
