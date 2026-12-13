#!/usr/bin/env bash
# ui-theme.sh - 主题命令：当前主题 / 列表 / 预览 / 套用（渲染引擎在 lib/render.sh）

import core/args core/path

# 状态文件按需解析：模块级 $(path.state_dir) 会让 --list/--preview 也白 fork 一次
THEME_STATE_FILE="${THEME_STATE_FILE:-}"

_theme_state_file() {
  [ -n "$THEME_STATE_FILE" ] || THEME_STATE_FILE="$(path.state_dir)/theme/current"
}

# 仓库与用户两层合并；同名只列一次（谁的生效由 theme_dir 决定）
theme_names() {
  import render
  local dir
  for dir in "$COLORS_DIR" "$THEMES_USER_DIR/colors"; do
    [ -d "$dir" ] || continue
    find "$dir" -mindepth 2 -maxdepth 2 -name colors.toml -printf '%h\n' | xargs -r -n1 basename
  done | sort -u
}

theme_list() { theme_names; }

theme_current() {
  _theme_state_file
  [ -f "$THEME_STATE_FILE" ] && cat "$THEME_STATE_FILE"
  return 0
}

theme_validate() {
  import render
  theme_dir "${1:-}" > /dev/null
}

theme_apply() {
  import render api/notify
  local theme="$1"
  if ! theme_validate "$theme"; then
    notify_error "主题 '$theme' 不存在，已忽略"
    return 1
  fi
  render_theme "$theme" || return 1
  _theme_state_file
  # THEME_STATE_FILE 可被外部覆盖成相对名，没有目录部分时不 mkdir（dirname 会返回 .）
  case "$THEME_STATE_FILE" in
    */*) mkdir -p "${THEME_STATE_FILE%/*}" ;;
  esac
  printf '%s\n' "$theme" > "$THEME_STATE_FILE"
  render_reload || true # 单个应用重载失败不中断切换（原因已在 render_reload 里报出）
  notify "已切换到主题: $theme"
}

theme_preview() {
  import render
  local dir file
  dir="$(theme_dir "${1:-}")" || return 0
  for file in "$dir/preview.jpg" "$COLORS_DIR/${1:-}/preview.jpg"; do
    [ -f "$file" ] && {
      printf '%s\n' "$file"
      return 0
    }
  done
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
  if args.has "-c" "--current"; then
    theme_current
    return 0
  fi
  if args.has "-l" "--list"; then
    theme_list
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
