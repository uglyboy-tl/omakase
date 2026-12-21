#!/usr/bin/env bash
# viewer.sh - 只读文本查看器：GUI 用 rofi markup，TUI 用 fzf 预览
# 调用方先 source ui.sh 并经过 ui_boot，SELECTOR_UI 已确定。

ROFI_VIEWER_THEME="$ROFI_THEME_DIR/omakase-viewer.rasi"

_viewer_colors_file() {
  omakase ui-theme --colors 2> /dev/null || true
}

# 按内容最大显示宽度缩放字号：以 80 列为基准，最低 8（如 fastfetch 约 112 列 → 8）
_VIEWER_FIT_COLUMNS=80
_VIEWER_MIN_FONT=8
_viewer_fit_font() { # <文件> <基准字号>
  local file="$1" size="${2:-12}" width fitted
  width="$(python3 "$OMAKASE_HOME/menu/python/ansi_width.py" < "$file" 2> /dev/null || printf '0')"
  case "$width" in '' | *[!0-9]*) width=0 ;; esac
  if [ "$width" -gt "$_VIEWER_FIT_COLUMNS" ]; then
    fitted=$((size * _VIEWER_FIT_COLUMNS / width))
    [ "$fitted" -lt "$_VIEWER_MIN_FONT" ] && fitted="$_VIEWER_MIN_FONT"
    size="$fitted"
  fi
  printf '%s' "$size"
}
viewer_tui() { # <文件> <提示>
  local file="$1" prompt="$2"
  local converter="$OMAKASE_HOME/menu/python/ansi_to_ansi.py"
  local colors_file quoted_file placeholder="(预览) - 按 Esc/← 返回"
  colors_file="$(_viewer_colors_file)"
  printf -v quoted_file '%q' "$file"

  printf '%s\n' "$placeholder" | fzf \
    --prompt "$prompt " \
    --height 100% \
    --border \
    --no-sort \
    --no-input \
    --preview "python3 $(printf '%q' "$converter") --colors $(printf '%q' "$colors_file") < $quoted_file 2>/dev/null" \
    --preview-window "up:92%:wrap" \
    --bind "left:abort,right:accept,esc:abort" \
    > /dev/null 2>&1 || true
}

viewer_gui() { # <文件> <提示> [字号]
  local file="$1" prompt="$2" font_size="${3:-12}"
  local converter="$OMAKASE_HOME/menu/python/ansi_to_pango.py"
  local rasi="$ROFI_VIEWER_THEME"
  local colors_file
  colors_file="$(_viewer_colors_file)"
  font_size="$(_viewer_fit_font "$file" "$font_size")"

  local -a theme_arg=()
  [ -f "$rasi" ] && theme_arg=(-theme "$rasi")
  # fastfetch 的 logo 靠字符宽度对齐，主题里的 monospace 不一定是真等宽；这里写死一个
  local rc=0
  { python3 "$converter" --colors "$colors_file" < "$file" 2> /dev/null || true; } |
    rofi -dmenu -markup-rows -no-custom "${theme_arg[@]}" \
      -theme-str "* { font: \"Maple Mono Normal CN $font_size\"; }" \
      -p "$prompt" > /dev/null 2>&1 || rc=$?
  return "$rc"
}

show_file() { # <文件> <提示> [字号]
  local file="$1" prompt="${2:-预览}" font_size="${3:-12}" rc=0
  [ -s "$file" ] || return 0
  case "${SELECTOR_UI:-tui}" in
    gui) viewer_gui "$file" "$prompt" "$font_size" || rc=$? ;;
    *) viewer_tui "$file" "$prompt" ;;
  esac
  # 查看窗关掉（← 退 1）只是返回上级；Esc（退 10）透传给菜单栈，其他错误照报
  case "$rc" in
    0 | 1) return 0 ;;
    *)
      printf 'omakase menu: 查看窗启动失败（rc=%s）\n' "$rc" >&2
      return "$rc"
      ;;
  esac
}

show_content() { # [--prompt <提示>] [--font-size <字号>] -- <命令...>
  local prompt="预览" font_size=12
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --prompt)
        [ "$#" -ge 2 ] || {
          printf 'show_content: --prompt 缺少值\n' >&2; return 1
        }
        prompt="$2"
        shift 2
        ;;
      --font-size)
        [ "$#" -ge 2 ] || {
          printf 'show_content: --font-size 缺少值\n' >&2; return 1
        }
        font_size="$2"
        shift 2
        ;;
      --)
        shift
        break
        ;;
      *) shift ;;
    esac
  done
  [ "$#" -gt 0 ] || {
    printf 'show_content: 缺少命令\n' >&2
    return 1
  }
  local tmp rc=0
  tmp="$(mktemp)"
  "$@" > "$tmp" 2> /dev/null || true
  show_file "$tmp" "$prompt" "$font_size" || rc=$?
  rm -f "$tmp"
  return "$rc"
}
# 带加载反馈地运行命令：输出写 <文件>，返回命令退出码。
# GUI 用 viewer 主题的居中窗（与结果查看器连续），TUI 在终端画进度条；不 fork sleep。
run_with_loading() { # <提示> <输出文件> <命令...>
  local prompt="$1" out="$2" pid rc=0 fd tick_dir
  shift 2
  tick_dir="$(mktemp -d)"
  mkfifo "$tick_dir/tick"
  exec {fd}<> "$tick_dir/tick"
  rm -rf "$tick_dir"
  "$@" > "$out" 2>&1 &
  pid=$!
  if [ "${SELECTOR_UI:-tui}" = gui ]; then
    _loading_gui "$prompt" "$pid" "$fd"
  else
    _loading_tui "$prompt" "$pid" "$fd"
  fi
  wait "$pid" || rc=$?
  exec {fd}<&-
  return "$rc"
}

_load_tick() { # <fd> <秒>：等一个 tick（沙盒里没有真 sleep 也不空转）
  IFS= read -r -t "$2" -u "$1" _ || true
}

_loading_tui() { # <提示> <pid> <fd>
  local prompt="$1" pid="$2" fd="$3" width=10 frame=0 fill i bar
  [ -t 2 ] || return 0
  while kill -0 "$pid" 2> /dev/null; do
    fill=$((frame % (width + 1)))
    bar=""
    for ((i = 0; i < width; i++)); do
      if [ "$i" -lt "$fill" ]; then bar+="#"; else bar+="."; fi
    done
    printf '\r\033[K%s [%s]' "$prompt" "$bar" >&2
    _load_tick "$fd" 0.1
    frame=$((frame + 1))
  done
  printf '\r\033[K' >&2
}

_loading_gui() { # <提示> <pid> <fd>
  local prompt="$1" pid="$2" fd="$3" rofi_pid=""
  local -a theme_arg=(-no-custom)
  [ -f "$ROFI_VIEWER_THEME" ] && theme_arg+=(-theme "$ROFI_VIEWER_THEME")
  rofi -dmenu "${theme_arg[@]}" \
    -theme-str '* { font: "Maple Mono Normal CN 12"; }' \
    < <(printf '%s\n' "$prompt") > /dev/null 2>&1 &
  rofi_pid=$!
  while kill -0 "$pid" 2> /dev/null; do
    _load_tick "$fd" 0.1
  done
  if kill -0 "$rofi_pid" 2> /dev/null; then
    kill "$rofi_pid" 2> /dev/null || true
  fi
  wait "$rofi_pid" 2> /dev/null || true
}
