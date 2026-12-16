#!/usr/bin/env bash
# api/screenshot/api.sh - 截图：区域 / 全屏，保存到截图目录并复制到剪贴板

import core/args config api/notify api/clipboard/api plugin/alias requires

_SCREENSHOT_BIN=""

screenshot_require_backend() {
  requires_check_self || {
    notify_error "截图不可用：缺 ${REQUIRES_MISSING:-后端}"
    return 1
  }
  _SCREENSHOT_BIN="${REQUIRES_COMMANDS[0]:-}"
  [ -n "$_SCREENSHOT_BIN" ] || {
    notify_error "截图不可用：requires 里没有可用的后端命令"
    return 1
  }
}

screenshot_save_dir() {
  local dir
  omakase_conf_var dir screenshot_dir
  [ -n "$dir" ] || dir="${XDG_PICTURES_DIR:-$HOME/Pictures}/Screenshots"
  printf '%s\n' "$dir"
}

# 后端命令由 requires 描述文件决定
_screenshot_shoot() { # <region|full>
  if [ "$1" = region ]; then "$_SCREENSHOT_BIN" -s; else "$_SCREENSHOT_BIN"; fi
}

screenshot_run() { # <region|full> <save|copy>
  local mode="$1" action="$2" dir file
  screenshot_require_backend || return 1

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
  plugin_alias_exec screenshot "$@" && return 0
  args.init "截图：region（默认）区域保存+复制 | full 全屏保存+复制 | copy 区域仅复制 | copy-full 全屏仅复制"
  args.add_options "ARG" "模式" "region（默认）| full | copy | copy-full"
  args.process "$@"
  local _args_name
  args.args _args_name
  declare -n pos="$_args_name"
  case "${pos[0]:-region}" in
    region) screenshot_run region save ;;
    full) screenshot_run full save ;;
    copy) screenshot_run region copy ;;
    copy-full) screenshot_run full copy ;;
    *)
      printf '未知模式：%s（region | full | copy | copy-full）\n' "${pos[0]}" >&2
      return 1
      ;;
  esac
}
