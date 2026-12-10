#!/usr/bin/env bash
# api/screenshot/api.sh - 截图：区域 / 全屏，保存到截图目录并复制到剪贴板

import core/args config api/notify/api api/clipboard/api

screenshot_require_maim() {
  command -v maim > /dev/null 2>&1 && return 0
  notify_error "截图需要 maim，请用你的包管理器装上"
  return 1
}

screenshot_save_dir() {
  local dir
  dir="$(omakase_conf screenshot_dir)"
  [ -n "$dir" ] || dir="${XDG_PICTURES_DIR:-$HOME/Pictures}/Screenshots"
  printf '%s\n' "$dir"
}

# 换后端（grim 等）只需改这里
_screenshot_shoot() { # <region|full>
  if [ "$1" = region ]; then maim -s; else maim; fi
}

screenshot_run() { # <region|full> <save|copy>
  local mode="$1" action="$2" dir file
  screenshot_require_maim || return 1

  if [ "$action" = copy ]; then
    # 先落临时文件：直接管道的话，用户按 Esc 取消也会被当成"复制成功"
    local tmp_img
    tmp_img="$(mktemp)" || return 1
    if _screenshot_shoot "$mode" > "$tmp_img"; then
      clipboard_put image/png "$tmp_img" && notify "截图已复制到剪贴板"
    fi
    rm -f "$tmp_img"
    return
  fi

  dir="$(screenshot_save_dir)"
  mkdir -p "$dir" || return 1
  file="$dir/$(date '+%Y-%m-%d_%H%M%S').png"
  if ! _screenshot_shoot "$mode" > "$file"; then
    rm -f "$file" # 用户按 Esc 取消：不算错误
    return 0
  fi
  clipboard_put image/png "$file" || true # 复制是尽力而为
  notify "截图已保存: $(basename "$file")"
}

screenshot_cli() {
  case "${1:-region}" in
    region | r | '') screenshot_run region save ;;
    full | f) screenshot_run full save ;;
    copy) screenshot_run region copy ;;
    copy-full) screenshot_run full copy ;;
    *)
      printf '用法: omakase screenshot [region|full|copy|copy-full]\n' >&2
      printf '  region（默认）区域截图并保存+复制 · full 全屏保存+复制\n  copy 区域截图仅复制 · copy-full 全屏仅复制\n' >&2
      return 1
      ;;
  esac
}
