#!/usr/bin/env bash
# ui.sh - 菜单层底座：开界面（ui_boot）+ 选一项（select_ui）+ 菜单循环（menu_loop）

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/../lib/core/import.sh"
import core/args core/path log

IMG_PREVIEW="$OMAKASE_HOME/lib/python/image_preview.py"
ROFI_THEME_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/rofi"
ROFI_PREVIEW_THEME="$ROFI_THEME_DIR/omakase-preview.rasi"
ROFI_MENU_THEME="$ROFI_THEME_DIR/omakase-menu.rasi"

# 默认为 auto：让 ui_boot 按「有图形会话就用 rofi，否则 fzf」自动选。
# 写死 tui 会让从 sxhkd 启动的命令（stdin 是 /dev/null）落到 fzf 上并立即退出，界面根本不出来。
: "${SELECTOR_UI:=auto}"

kitty_graphics_supported() {
  [ -n "${GHOSTTY_RESOURCES_DIR:-}" ] || [ -n "${KITTY_WINDOW_ID:-}" ] && return 0
  case "${TERM:-}" in
    *kitty* | *ghostty*) return 0 ;;
  esac
  case "${TERM_PROGRAM:-}" in
    ghostty | WezTerm | wezterm) return 0 ;;
  esac
  if [ -n "${TMUX:-}" ] && command -v tmux > /dev/null 2>&1; then
    case "$(tmux display-message -p '#{client_termname}' 2> /dev/null)" in
      *kitty* | *ghostty* | *wezterm*) return 0 ;;
    esac
  fi
  return 1
}

_selector_parse_args() {
  SELECTOR_PROMPT="选择" SELECTOR_HEADER="" SELECTOR_DATA="" SELECTOR_SELECTED=""
  SELECTOR_HEIGHT="40%" SELECTOR_IMAGE_CMD="" SELECTOR_PREVIEW_WINDOW="right:60%"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -p | --prompt)
        SELECTOR_PROMPT="${2:-}"; shift 2
        ;;
      -h | --header)
        SELECTOR_HEADER="${2:-}"; shift 2
        ;;
      -d | --data)
        SELECTOR_DATA="${2:-}"; shift 2
        ;;
      -s | --selected)
        SELECTOR_SELECTED="${2:-}"; shift 2
        ;;
      -H | --height)
        SELECTOR_HEIGHT="${2:-}"; shift 2
        ;;
      -i | --image-cmd)
        SELECTOR_IMAGE_CMD="${2:-}"; shift 2
        ;;
      -W | --preview-window)
        SELECTOR_PREVIEW_WINDOW="${2:-}"; shift 2
        ;;
      *) shift ;;
    esac
  done
}

# $1 是 nameref，内部变量都以 `__` 开头，避免与调用方的变量名冲突。
_list_index_of() { # <输出变量> <列表> <内容>
  local -n __idx_out="$1"
  local __list="$2" __want="$3" __line __n=0
  __idx_out=-1
  while IFS= read -r __line; do
    if [ "$__line" = "$__want" ]; then
      __idx_out="$__n"; return 0
    fi
    __n=$((__n + 1))
  done <<< "$__list"
}

_list_line_at() { # <输出变量> <列表> <索引>
  local -n __line_out="$1"
  local __list="$2" __want="$3" __line __n=0
  __line_out=""
  while IFS= read -r __line; do
    if [ "$__n" -eq "$__want" ]; then
      __line_out="$__line"; return 0
    fi
    __n=$((__n + 1))
  done <<< "$__list"
}

fzf_selector() {
  _selector_parse_args "$@"
  local prompt="$SELECTOR_PROMPT" header="$SELECTOR_HEADER" data="$SELECTOR_DATA"
  local selected="$SELECTOR_SELECTED" height="$SELECTOR_HEIGHT"
  local image_cmd="$SELECTOR_IMAGE_CMD" preview_window="$SELECTOR_PREVIEW_WINDOW"

  local selected_row=0
  if [[ -n "$selected" && -n "$data" ]]; then
    _list_index_of selected_row "$data" "$selected"
  fi

  local fzf_args=(
    --prompt "$prompt"
    --height "$height"
    --border
  )

  if [[ -n "$image_cmd" && -x "$IMG_PREVIEW" ]] && kitty_graphics_supported; then
    fzf_args+=(--preview "${IMG_PREVIEW} \"\$($image_cmd)\"" --preview-window "$preview_window")
  else
    fzf_args+=(--no-preview)
  fi

  # 左右方向键：→ 等于回车(接受)，← 等于 Esc(取消)
  fzf_args+=(--bind "left:abort,right:accept")

  [[ -n "$header" ]] && fzf_args+=(--header "$header")
  [[ $selected_row -gt 0 ]] && fzf_args+=(--bind "load:pos:$((selected_row + 1))")

  local result
  result=$(echo "$data" | fzf "${fzf_args[@]}" 2> /dev/null) || return 1
  echo "$result"
}

_rofi_icon_worker() {
  local i="$1" line quoted_line icon
  line="$(cat "${ROFI_TMPDIR}/in.${i}")"
  quoted_line="$(printf %q "$line")"
  icon="$(eval "${ROFI_IMAGE_CMD//\{\}/$quoted_line}" 2> /dev/null || true)"
  if [ -n "$icon" ] && [ -f "$icon" ]; then
    printf '%s\0icon\x1f%s' "$line" "$icon" > "${ROFI_TMPDIR}/out.${i}"
  else
    printf '%s' "$line" > "${ROFI_TMPDIR}/out.${i}"
  fi
}
export -f _rofi_icon_worker

# rofi 只允许一个实例（它用 pidfile 锁）：已有实例时新调用会直接退出，屏幕上什么都不发生。
# 返回 0 = 被占用（已把原因说出去），调用方据此放弃本次弹窗。
rofi_busy_guard() {
  local pidfile="${XDG_RUNTIME_DIR:-/tmp}/rofi.pid" pid comm
  [ -f "$pidfile" ] || return 1
  pid="$(cat "$pidfile" 2> /dev/null)" || return 1
  case "$pid" in '' | *[!0-9]*) return 1 ;; esac
  [ -d "/proc/$pid" ] || return 1 # 陈旧 pidfile 交给 rofi 自己清
  comm="$(cat "/proc/$pid/comm" 2> /dev/null)" || return 1
  [ "$comm" = rofi ] || return 1
  printf 'omakase: 另一个 rofi 还开着（pid %s），先关掉它再试\n' "$pid" >&2
  if [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; then
    omakase notify -e "另一个 rofi 还开着（pid $pid），先关掉它再试" 2> /dev/null
  fi
  return 0
}

rofi_selector() {
  rofi_busy_guard && return 1
  _selector_parse_args "$@"
  local prompt="$SELECTOR_PROMPT" data="$SELECTOR_DATA" selected="$SELECTOR_SELECTED"
  local image_cmd="$SELECTOR_IMAGE_CMD"

  local selected_row=0
  if [[ -n "$selected" && -n "$data" ]]; then
    _list_index_of selected_row "$data" "$selected"
  fi

  local result
  if [[ -n "$image_cmd" ]]; then
    # \0icon\x1f 由 rofi 解析、不进入返回值；并行解析以保持顺序（串行 spawn 明显变慢）。
    local tmpdir n=0 line
    tmpdir="$(mktemp -d)"
    while IFS= read -r line; do
      [[ -z "$line" ]] && continue
      printf '%s' "$line" > "$tmpdir/in.$n"
      n=$((n + 1))
    done <<< "$data"

    if [ "$n" -gt 0 ]; then
      ROFI_IMAGE_CMD="$image_cmd" ROFI_TMPDIR="$tmpdir" \
        xargs -P "${ROFI_IMAGE_JOBS:-8}" -I{} bash -c '_rofi_icon_worker "$@"' _ {} < <(seq 0 $((n - 1)))
    fi

    local -a theme_arg=()
    [ -f "$ROFI_PREVIEW_THEME" ] && theme_arg=(-theme "$ROFI_PREVIEW_THEME")
    result=$(
      {
        local i
        for ((i = 0; i < n; i++)); do
          # worker 崩掉会少一行，整列就会错位（选中 A 却执行 B），所以缺失时退回原行
          if [ -s "$tmpdir/out.$i" ]; then cat "$tmpdir/out.$i"; else cat "$tmpdir/in.$i"; fi
          printf '\n'
        done
      } | rofi -dmenu "${theme_arg[@]}" -p "$prompt" -selected-row "$selected_row"
    ) || {
      rm -rf "$tmpdir"; return 1
    }
    rm -rf "$tmpdir"
  else
    local -a theme_arg=()
    [ -f "$ROFI_MENU_THEME" ] && theme_arg=(-theme "$ROFI_MENU_THEME")
    result=$(echo "$data" | rofi -dmenu "${theme_arg[@]}" -p "$prompt" -selected-row "$selected_row") || return 1
  fi
  echo "$result"
}

selector_available_ui() {
  if selector_gui_supported; then
    printf 'gui'
  elif command -v fzf > /dev/null 2>&1; then
    printf 'tui'
  else
    return 1
  fi
}

select_ui() {
  local ui="${SELECTOR_UI:-auto}"

  if [ "$ui" = "tui" ] && ! command -v fzf > /dev/null 2>&1; then
    ui=auto
  fi

  case "$ui" in
    tui)
      fzf_selector "$@"
      ;;
    gui | auto)
      if selector_gui_supported; then
        rofi_selector "$@"
      elif command -v fzf > /dev/null 2>&1; then
        fzf_selector "$@"
      else
        printf 'omakase: 没有可用的界面（需要 rofi + 图形会话，或 fzf）\n' >&2
        return 1
      fi
      ;;
  esac
}

selector_gui_supported() {
  command -v rofi > /dev/null 2>&1 &&
    { [ -n "${DISPLAY:-}" ] || [ -n "${WAYLAND_DISPLAY:-}" ]; }
}

# 选择界面：调用方的 args 解析过 --gui/--tui，这里读结果；auto 时按有没有图形会话探测
ui_boot() {
  args.has "--gui" && export SELECTOR_UI=gui
  args.has "--tui" && export SELECTOR_UI=tui
  local want="${SELECTOR_UI:-auto}"
  if [ "$want" = "auto" ]; then
    want="$(selector_available_ui || printf 'gui')"
  fi
  SELECTOR_UI="$want"
  export SELECTOR_UI
  if [ "$SELECTOR_UI" = gui ]; then
    log.redirect
  fi
}

# 页面开头：解析本页参数（--gui/--tui 由 ui_boot 读）再开界面。所有 menu-*.sh 的第一句
page_boot() { # <描述> [本页参数...]
  args.init "${1:-}"
  shift || true
  args.add_options "gui" "" "用 rofi（有图形会话时的默认）"
  args.add_options "tui" "" "用 fzf"
  args.process "$@"
  ui_boot
}

# 单选项页：显示当前值，选中就执行 <命令> <选中项>，Esc 退出。
# <命令> 要能响应 --current / --list / --preview <项>，切换命令是 <命令> <选中项>。
page_pick() { # <名词> <命令...>
  local what="$1"
  shift
  local -a cmd=("$@")
  local current choice preview
  # current 只在切换后变，缓存住：每轮少一次 omakase 子进程（约 14ms）
  current="$("${cmd[@]}" --current)"
  # %q 保住命令里的空格与引号（preview 是交给 shell 求值的字符串）
  printf -v preview '%q ' "${cmd[@]}"
  while true; do
    choice="$(select_ui \
      -p "当前$what：${current:-无}" \
      -d "$("${cmd[@]}" --list)" \
      -s "$current" \
      -i "${preview}--preview {}")" || exit 0
    [ -n "$choice" ] || exit 0
    "${cmd[@]}" "$choice" || continue
    current="$choice"
  done
}

# 子菜单返回此码表示要退出整个菜单栈；中间层原样传播，入口菜单(--root)捕获后以 0 退出。
MENU_EXIT_ALL=10

menu_loop() {
  local root=0 prompt="$1" items_cmd="$2" handler="$3"
  shift 3
  [ "${1:-}" = "--root" ] && root=1

  # 记住上次选中项的“位”而非内容：内容会随状态变（如开关的开/关标签）。
  local last_idx=-1

  while true; do
    local items choice sel="" rc=0
    items="$("$items_cmd")"
    # 空列表不弹窗：插件页可能一个 menu_label 都没有，主题/壁纸页也可能没装图集
    [ -n "$items" ] || {
      printf 'omakase menu: %s页没有任何可选项\n' "$prompt" >&2
      return 2
    }

    [ "$last_idx" -ge 0 ] && _list_line_at sel "$items" "$last_idx"

    choice=$(select_ui -p "$prompt" -d "$items" -s "$sel") || return 0
    [ -n "$choice" ] || return 0

    _list_index_of last_idx "$items" "$choice"

    "$handler" "$choice" "$last_idx" || rc=$?
    if [ "$rc" -eq "$MENU_EXIT_ALL" ]; then
      [ "$root" -eq 1 ] && exit 0 || exit "$MENU_EXIT_ALL"
    elif [ "$rc" -ne 0 ]; then
      return "$rc"
    fi
  done
}
