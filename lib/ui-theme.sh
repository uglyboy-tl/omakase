#!/usr/bin/env bash
# ui-theme.sh - 主题命令：当前主题 / 列表 / 预览 / 套用（渲染引擎在 lib/render.sh）

import core/args config api/notify/api render

THEME_STATE_FILE="${THEME_STATE_FILE:-$(path.state_dir)/theme/current}"

theme_names() {
  [ -d "$COLORS_DIR" ] || return 0
  find "$COLORS_DIR" -mindepth 2 -maxdepth 2 -name colors.toml -printf '%h\n' | xargs -r -n1 basename | sort
}

theme_list() { theme_names; }

theme_current() {
  [ -f "$THEME_STATE_FILE" ] && cat "$THEME_STATE_FILE"
  return 0
}

theme_validate() {
  case "${1:-}" in '' | */* | *..*) return 1 ;; esac
  [ -f "$COLORS_DIR/$1/colors.toml" ]
}

theme_apply() {
  local theme="$1"
  if ! theme_validate "$theme"; then
    notify_error "主题 '$theme' 不存在，已忽略"
    return 1
  fi
  render_theme "$theme" || return 1
  mkdir -p "$(dirname "$THEME_STATE_FILE")"
  printf '%s\n' "$theme" > "$THEME_STATE_FILE"
  render_reload || true # 单个应用重载失败不中断切换（原因已在 render_reload 里报出）
  notify "已切换到主题: $theme"
}

theme_preview() {
  local file="$COLORS_DIR/${1:-}/preview.jpg"
  [ -f "$file" ] && printf '%s\n' "$file"
  return 0
}

theme_cli() {
  args.init "换主题：--list 列主题、--current 看当前、给主题名直接换"
  args.add_options "list" "l" "列出主题，一行一个"
  args.add_options "current" "c" "打印当前主题"
  args.add_options "preview" "p" "打印某个主题预览图的路径" "VALUE"
  args.add_options "ARG" "主题名" "要切换到的主题"
  args.process "$@"
  # shellcheck disable=SC2155 # nameref 拆两句会变成给目标赋值
  declare -n pos=$(args.args)
  if args.has "-l" "--list"; then
    theme_list
    return 0
  fi
  if args.has "-c" "--current"; then
    theme_current
    return 0
  fi
  if args.has "-p" "--preview"; then
    theme_preview "$(args.get "-p" "--preview")"
    return 0
  fi
  if [ "${#pos[@]}" -gt 0 ]; then
    theme_apply "${pos[0]}"
    return
  fi
  args.show_help >&2
  return 1
}
