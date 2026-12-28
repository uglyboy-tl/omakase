#!/usr/bin/env bash
# rofi.sh - GUI 界面适配器：rofi 选择器、图标协议、查看器、加载提示
# 只由 ui.sh 按后端名加载；业务层不直接调用这里。

ROFI_THEME_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/rofi"
ROFI_PREVIEW_THEME="$ROFI_THEME_DIR/omakase-preview.rasi"
ROFI_MENU_THEME="$ROFI_THEME_DIR/omakase-menu.rasi"
ROFI_VIEWER_THEME="$ROFI_THEME_DIR/omakase-viewer.rasi"

rofi_supports() {
  case "${1:-}" in
    icons | preview | columns | log_redirect) return 0 ;;
    *) return 1 ;;
  esac
}

rofi_format_row() {
  printf '%s\t\t\t%s\n' "${1:-}" "${2:-}"
}

# rofi 的 dmenu 输入：每行可带 `\0icon\x1f<图片路径>`，rofi 只在渲染到该行时才读图。
_rofi_icon_worker() { # <序号>：跑一次 -i 的命令，写出该行的 out.<序号>
  # 由 `xargs ... bash -c` 起的新 shell 调用，必须导出
  local i="$1" line="" quoted_line icon
  IFS= read -r line < "${ROFI_TMPDIR}/in.${i}" || true
  quoted_line="$(printf %q "$line")"
  icon="$(eval "${ROFI_IMAGE_CMD//\{\}/$quoted_line}" 2> /dev/null || true)"
  if [ -n "$icon" ] && [ -f "$icon" ]; then
    printf '%s\0icon\x1f%s\n' "$line" "$icon" > "${ROFI_TMPDIR}/out.${i}"
  else
    printf '%s\n' "$line" > "${ROFI_TMPDIR}/out.${i}"
  fi
}
export -f _rofi_icon_worker

# <映射文件>：名字<TAB>路径已经一次取好，本地拼图标（stdin 是候选行）
_rofi_rows_from_map() {
  local map="$1" line icon
  local -A icon_of=()
  while IFS=$'\t' read -r line icon; do
    [ -n "$line" ] && icon_of["$line"]="$icon"
  done < "$map"
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    icon="${icon_of["$line"]:-}"
    # 没图的行也要输出，否则会从列表里消失
    if [ -n "$icon" ] && [ -f "$icon" ]; then
      printf '%s\0icon\x1f%s\n' "$line" "$icon"
    else
      printf '%s\n' "$line"
    fi
  done
}

# <命令模板>：每行并行跑一次命令（占位符 {}），需要真渲染的页面（字体样张）走这条。
# 序号补零到 3 位（决定 cat 的顺序）：项数 < 1000，菜单页远达不到。
_rofi_rows_from_cmd() {
  local image_cmd="$1" tmp n=0 line
  tmp="$(mktemp -d)"
  local idx
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    printf -v idx '%03d' "$n"
    printf '%s' "$line" > "$tmp/in.$idx"
    n=$((n + 1))
  done
  if [ "$n" -gt 0 ]; then
    # 一行一个 worker 并行：多行塞给同一个 worker 会在 worker 内变串行，实测没有收益
    ROFI_IMAGE_CMD="$image_cmd" ROFI_TMPDIR="$tmp" \
      xargs -P "${ROFI_IMAGE_JOBS:-8}" -I{} bash -c '_rofi_icon_worker "$@"' _ {} \
      < <(for ((i = 0; i < n; i++)); do printf '%03d\n' "$i"; done) || true
    # 少一行会让「选中 A 却执行 B」：按数量校验，缺行就整次失败
    local -a outs=("$tmp"/out.*)
    local have=0
    [ -e "${outs[0]:-}" ] && have=${#outs[@]}
    if [ "$have" -ne "$n" ]; then
      printf 'omakase: 图标解析失败（%d/%d 行），取消本次菜单\n' "$have" "$n" >&2
      rm -rf "$tmp"
      return 1
    fi
    cat "$tmp"/out.*
  fi
  rm -rf "$tmp"
}

# rofi 只允许一个实例（它用 pidfile 锁）：已有实例时新调用会直接退出，屏幕上什么都不发生。
# 返回 0 = 被占用（已把原因说出去），调用方据此放弃本次弹窗。
rofi_busy_guard() {
  local pidfile="${XDG_RUNTIME_DIR:-/tmp}/rofi.pid" pid="" comm=""
  [ -f "$pidfile" ] || return 1
  IFS= read -r pid < "$pidfile" || true
  case "$pid" in '' | *[!0-9]*) return 1 ;; esac
  [ -d "/proc/$pid" ] || return 1 # 陈旧 pidfile 交给 rofi 自己清
  IFS= read -r comm < "/proc/$pid/comm" || true
  [ "$comm" = rofi ] || return 1
  printf 'omakase: 另一个 rofi 还开着（pid %s），先关掉它再试\n' "$pid" >&2
  if [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; then
    omakase notify -e "另一个 rofi 还开着（pid $pid），先关掉它再试" 2> /dev/null
  fi
  return 0
}

rofi_select() {
  rofi_busy_guard && return 1
  _ui_parse_select "$@"
  local prompt="$UI_SELECT_PROMPT" data="$UI_SELECT_DATA" selected="$UI_SELECT_SELECTED"
  local image_cmd="$UI_SELECT_IMAGE_CMD" icon_map="$UI_SELECT_ICON_MAP"

  local selected_row=0
  [[ -n "$selected" && -n "$data" ]] && ui_index_of selected_row "$data" "$selected"

  local -a theme_arg=() reset_arg=()
  local result rc=0
  [ "$UI_SELECT_RESET" = 1 ] && reset_arg=(-kb-custom-2 "Alt+r")

  # 没有图标：数据直接交给 rofi，不落临时文件
  if [[ -z "$icon_map" && -z "$image_cmd" ]]; then
    [ -f "$ROFI_MENU_THEME" ] && theme_arg=(-theme "$ROFI_MENU_THEME")
    result=$(rofi -dmenu "${theme_arg[@]}" "${reset_arg[@]}" -p "$prompt" -selected-row "$selected_row" <<< "$data") || rc=$?
    [[ "$rc" -eq 0 ]] || return "$rc"
    printf '%s\n' "$result"
    return 0
  fi

  # 有图标：先拼出整份输入（映射=本地，命令=并行 worker），再一次性喂给 rofi
  local rows
  rows="$(mktemp)"
  if [[ -n "$icon_map" ]]; then
    _rofi_rows_from_map "$icon_map" <<< "$data" > "$rows" || {
      rm -f "$rows"
      return 1
    }
  else
    _rofi_rows_from_cmd "$image_cmd" <<< "$data" > "$rows" || {
      rm -f "$rows"
      return 1
    }
  fi
  [ -f "$ROFI_PREVIEW_THEME" ] && theme_arg=(-theme "$ROFI_PREVIEW_THEME")
  result=$(rofi -dmenu "${theme_arg[@]}" "${reset_arg[@]}" -p "$prompt" -selected-row "$selected_row" < "$rows") || rc=$?
  rm -f "$rows"
  [[ "$rc" -eq 0 ]] || return "$rc"
  printf '%s\n' "$result"
}

# 按内容最大显示宽度缩放字号：以 80 列为基准，最低 8（如 fastfetch 约 112 列 → 8）
_ROFI_VIEW_FIT_COLUMNS=80
_ROFI_VIEW_MIN_FONT=8
_rofi_fit_font() { # <宽度> <基准字号>
  local width="${1:-0}" size="${2:-12}" fitted
  case "$width" in '' | *[!0-9]*) width=0 ;; esac
  if [ "$width" -gt "$_ROFI_VIEW_FIT_COLUMNS" ]; then
    fitted=$((size * _ROFI_VIEW_FIT_COLUMNS / width))
    [ "$fitted" -lt "$_ROFI_VIEW_MIN_FONT" ] && fitted="$_ROFI_VIEW_MIN_FONT"
    size="$fitted"
  fi
  printf '%s' "$size"
}

rofi_show() { # <文件> <提示> [字号]
  local file="$1" prompt="$2" font_size="${3:-12}" width=0 rc=0
  local converter="$OMAKASE_HOME/menu/backends/rofi/ansi_to_pango.py"
  # 主题调色板只影响 rofi 的 Pango 渲染，由 rofi 后端自己按公开命令取
  local colors_file
  colors_file="$(omakase ui-theme --colors-file 2> /dev/null || true)"

  local -a theme_arg=()
  [ -f "$ROFI_VIEWER_THEME" ] && theme_arg=(-theme "$ROFI_VIEWER_THEME")
  # 一次 Python 解析同时给出宽度与 Pango 输出；首个制表行不进入 rofi
  {
    IFS= read -r width || width=0
    font_size="$(_rofi_fit_font "$width" "$font_size")"
    # fastfetch 的 logo 靠字符宽度对齐，主题里的 monospace 不一定是真等宽；这里写死一个
    rofi -dmenu -markup-rows -no-custom "${theme_arg[@]}" \
      -theme-str "* { font: \"Maple Mono Normal CN $font_size\"; }" \
      -p "$prompt" > /dev/null 2>&1 || rc=$?
  } < <(python3 "$converter" --colors "$colors_file" --with-width < "$file" 2> /dev/null || true)
  case "$rc" in
    0 | 1) return 0 ;;
    "$UI_EXIT_ALL") return "$UI_EXIT_ALL" ;;
    *) return "$rc" ;;
  esac
}

rofi_loading() { # <提示> <pid> <fd>
  local prompt="$1" pid="$2" fd="$3" rofi_pid=""
  local -a theme_arg=(-no-custom)
  [ -f "$ROFI_VIEWER_THEME" ] && theme_arg+=(-theme "$ROFI_VIEWER_THEME")
  rofi -dmenu "${theme_arg[@]}" \
    -theme-str '* { font: "Maple Mono Normal CN 12"; }' \
    <<< "$prompt" > /dev/null 2>&1 &
  rofi_pid=$!
  while kill -0 "$pid" 2> /dev/null; do
    _ui_tick "$fd" 0.1
  done
  if kill -0 "$rofi_pid" 2> /dev/null; then
    kill "$rofi_pid" 2> /dev/null || true
  fi
  wait "$rofi_pid" 2> /dev/null || true
}
