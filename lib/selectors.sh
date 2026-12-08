#!/usr/bin/env bash
# selectors.sh - 通用选择器：fzf(tui) / rofi(gui) 两种界面，供其他脚本复用。

[[ -n "${_SELECTORS_LOADED:-}" ]] && return 0
_SELECTORS_LOADED=1

: "${XDG_STATE_HOME:=$HOME/.local/state}"
: "${XDG_DATA_HOME:=$HOME/.local/share}"
# OMAKASE_HOME 由入口脚本 export；被单独 source 时自定位到仓库根
: "${OMAKASE_HOME:=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)}"
export OMAKASE_HOME

IMG_PREVIEW="$OMAKASE_HOME/lib/img-preview.py"
# rasi 是渲染产物，与 colors.rasi 同目录，@import "colors" 才找得到
ROFI_THEME_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/rofi"
ROFI_PREVIEW_THEME="$ROFI_THEME_DIR/omakase-preview.rasi"
ROFI_SETTINGS_THEME="$ROFI_THEME_DIR/omakase-settings.rasi"

# 默认为 auto：让 ui_boot 按「有图形会话就用 rofi，否则 fzf」自动选。
# 写死 tui 会让从 sxhkd 启动的命令（stdin 是 /dev/null）落到 fzf 上并立即退出，界面根本不出来。
: "${SELECTOR_UI:=auto}"

# 忽略 SIGPIPE；stdout 不是终端时改写到日志：从 sxhkd 启动时 stdout 是 socket，
# 写到无读方的管道会 EPIPE 并在 set -e 下中断。
epipe_init() {
  trap '' PIPE
  if ! [ -t 1 ]; then
    local log
    log="${OMAKASE_LOG_DIR:-${XDG_STATE_HOME}/omakase/logs}/$(basename "${0:-script}").log"
    mkdir -p "$(dirname "$log")"
    omakase_log_trim "$log"
    exec >> "$log" 2>&1
  fi
}

# 检测终端是否支持 kitty 图形协议（ghostty/kitty/wezterm；tmux 下查外层客户端）
kitty_graphics_supported() {
  [ -n "${GHOSTTY_RESOURCES_DIR:-}" ] || [ -n "${KITTY_WINDOW_ID:-}" ] && return 0
  case "${TERM:-}" in
    *kitty* | *ghostty*) return 0 ;;
  esac
  case "${TERM_PROGRAM:-}" in
    ghostty | WezTerm | wezterm) return 0 ;;
  esac
  if [ -n "${TMUX:-}" ] && command -v tmux >/dev/null 2>&1; then
    case "$(tmux display-message -p '#{client_termname}' 2>/dev/null)" in
      *kitty* | *ghostty* | *wezterm*) return 0 ;;
    esac
  fi
  return 1
}

# 两个选择器共有的选项解析（fzf 另用 -h/-H/-W，rofi 收到不用而已）。结果写进 SELECTOR_* 全局变量。
_selector_parse_args() {
  SELECTOR_PROMPT="选择" SELECTOR_HEADER="" SELECTOR_DATA="" SELECTOR_SELECTED=""
  SELECTOR_HEIGHT="40%" SELECTOR_IMAGE_CMD="" SELECTOR_PREVIEW_WINDOW="right:60%"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -p | --prompt) SELECTOR_PROMPT="$2"; shift 2 ;;
      -h | --header) SELECTOR_HEADER="$2"; shift 2 ;;
      -d | --data) SELECTOR_DATA="$2"; shift 2 ;;
      -s | --selected) SELECTOR_SELECTED="$2"; shift 2 ;;
      -H | --height) SELECTOR_HEIGHT="$2"; shift 2 ;;
      -i | --image-cmd) SELECTOR_IMAGE_CMD="$2"; shift 2 ;;
      -W | --preview-window) SELECTOR_PREVIEW_WINDOW="$2"; shift 2 ;;
      *) shift ;;
    esac
  done
}

# 在换行分隔的列表里定位内容所在行号（0 基，找不到为 -1），结果写进变量 $1。
# $1 是 nameref，内部变量都以 `__` 开头，避免与调用方的变量名冲突。
_list_index_of() { # <输出变量> <列表> <内容>
  local -n __idx_out="$1"
  local __list="$2" __want="$3" __line __n=0
  __idx_out=-1
  while IFS= read -r __line; do
    if [ "$__line" = "$__want" ]; then __idx_out="$__n"; return 0; fi
    __n=$((__n + 1))
  done <<< "$__list"
}

# _list_index_of 的逆操作：取第 <索引> 行（0 基，越界为空）。
_list_line_at() { # <输出变量> <列表> <索引>
  local -n __line_out="$1"
  local __list="$2" __want="$3" __line __n=0
  __line_out=""
  while IFS= read -r __line; do
    if [ "$__n" -eq "$__want" ]; then __line_out="$__line"; return 0; fi
    __n=$((__n + 1))
  done <<< "$__list"
}

# fzf 选择器：用户选择的内容走 stdout；0=成功, 1=取消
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
    # {} 由 fzf 替换
    fzf_args+=(--preview "${IMG_PREVIEW} \"\$($image_cmd)\"" --preview-window "$preview_window")
  else
    fzf_args+=(--no-preview)
  fi

  # 左右方向键：→ 等于回车(接受)，← 等于 Esc(取消)
  fzf_args+=(--bind "left:abort,right:accept")

  [[ -n "$header" ]] && fzf_args+=(--header "$header")
  [[ $selected_row -gt 0 ]] && fzf_args+=(--bind "load:pos:$((selected_row + 1))")

  local result
  result=$(echo "$data" | fzf "${fzf_args[@]}" 2>/dev/null) || return 1
  echo "$result"
}

# rofi 图标并行解析的 worker（经 export -f 供 xargs 的子 bash 调用）。
_rofi_icon_worker() {
  local i="$1" line quoted_line icon
  line="$(cat "${ROFI_TMPDIR}/in.${i}")"
  quoted_line="$(printf %q "$line")"
  icon="$(eval "${ROFI_IMAGE_CMD//\{\}/$quoted_line}" 2>/dev/null || true)"
  if [ -n "$icon" ] && [ -f "$icon" ]; then
    printf '%s\0icon\x1f%s' "$line" "$icon" > "${ROFI_TMPDIR}/out.${i}"
  else
    printf '%s' "$line" > "${ROFI_TMPDIR}/out.${i}"
  fi
}
export -f _rofi_icon_worker

# rofi 选择器：用户选择的内容走 stdout；0=成功, 1=取消
# 插件自己的 rasi 路径：<config>/rofi/plugins/<id>/<id>.rasi（由 `omakase theme` 渲染）
rofi_plugin_theme() { # <id>
  printf '%s/rofi/plugins/%s/%s.rasi' "${XDG_CONFIG_HOME:-$HOME/.config}" "$1" "$1"
}

# rofi 只允许一个实例（它用 pidfile 锁）：已有实例时新调用会直接退出，屏幕上什么都不发生。
# 返回 0 = 被占用（已把原因说出去），调用方据此放弃本次弹窗。
rofi_busy_guard() {
  local pidfile="${XDG_RUNTIME_DIR:-/tmp}/rofi.pid" pid comm
  [ -f "$pidfile" ] || return 1
  pid="$(cat "$pidfile" 2>/dev/null)" || return 1
  case "$pid" in '' | *[!0-9]*) return 1 ;; esac
  [ -d "/proc/$pid" ] || return 1 # 陈旧 pidfile 交给 rofi 自己清
  comm="$(cat "/proc/$pid/comm" 2>/dev/null)" || return 1
  [ "$comm" = rofi ] || return 1
  printf 'omakase: 另一个 rofi 还开着（pid %s），先关掉它再试\n' "$pid" >&2
  if [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; then
    notify_error "另一个 rofi 还开着（pid $pid），先关掉它再试" "omakase" 2>/dev/null || true
  fi
  return 0
}

rofi_selector() {
  rofi_busy_guard && return 1
  _selector_parse_args "$@"
  local prompt="$SELECTOR_PROMPT" data="$SELECTOR_DATA" selected="$SELECTOR_SELECTED"
  local image_cmd="$SELECTOR_IMAGE_CMD"

  # 左右方向键：→ 等于回车(接受)，← 等于 Esc(取消)。
  # rofi 默认把 Left/Right 绑给 kb-move-char-back/forward，需先腾出这两个键。
  local kb_move_back="Control+b"
  local kb_move_forward="Control+f"
  local accept_keys="Control+j,Control+m,Return,KP_Enter,Right"
  local cancel_keys="Escape,Control+g,Control+bracketleft,Left"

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
      } | rofi -dmenu "${theme_arg[@]}" -p "$prompt" -selected-row "$selected_row" \
            -kb-move-char-back "$kb_move_back" -kb-move-char-forward "$kb_move_forward" \
            -kb-accept-entry "$accept_keys" -kb-cancel "$cancel_keys"
    ) || { rm -rf "$tmpdir"; return 1; }
    rm -rf "$tmpdir"
  else
    local -a theme_arg=()
    [ -f "$ROFI_SETTINGS_THEME" ] && theme_arg=(-theme "$ROFI_SETTINGS_THEME")
    result=$(echo "$data" | rofi -dmenu "${theme_arg[@]}" -p "$prompt" -selected-row "$selected_row" \
      -kb-move-char-back "$kb_move_back" -kb-move-char-forward "$kb_move_forward" \
      -kb-accept-entry "$accept_keys" -kb-cancel "$cancel_keys") || return 1
  fi
  echo "$result"
}

# 当前可用的界面：gui(rofi) 优先（本项目面向桌面会话），无图形会话时才用 tui(fzf)。
selector_available_ui() {
  if selector_gui_supported; then
    printf 'gui'
  elif command -v fzf >/dev/null 2>&1; then
    printf 'tui'
  else
    return 1
  fi
}

# 统一选择器：rofi 是 core，fzf 只是「无 GUI 或偏好 TUI」时的替代。
select_ui() {
  local ui="${SELECTOR_UI:-auto}"

  if [ "$ui" = "tui" ] && ! command -v fzf >/dev/null 2>&1; then
    ui=auto
  fi

  case "$ui" in
    tui)
      fzf_selector "$@"
      ;;
    gui | auto)
      if selector_gui_supported; then
        rofi_selector "$@"
      elif command -v fzf >/dev/null 2>&1; then
        fzf_selector "$@"
      else
        printf 'omakase: 没有可用的界面（需要 rofi + 图形会话，或 fzf）\n' >&2
        return 1
      fi
      ;;
  esac
}

selector_gui_supported() {
  command -v rofi >/dev/null 2>&1 \
    && { [ -n "${DISPLAY:-}" ] || [ -n "${WAYLAND_DISPLAY:-}" ]; }
}
