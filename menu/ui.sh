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
  SELECTOR_HEIGHT="40%" SELECTOR_IMAGE_CMD="" SELECTOR_ICON_MAP="" SELECTOR_PREVIEW_WINDOW="right:60%"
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
      -I | --icon-map)
        SELECTOR_ICON_MAP="${2:-}"; shift 2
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
  local image_cmd="$SELECTOR_IMAGE_CMD" icon_map="$SELECTOR_ICON_MAP" preview_window="$SELECTOR_PREVIEW_WINDOW"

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

# rofi 的 dmenu 输入：每行可带 `\0icon\x1f<图片路径>`，rofi 只在渲染到该行时才读图。
_rofi_icon_worker() { # <序号>：跑一次 -i 的命令，写出该行的 out.<序号>
  # 由 `xargs ... bash -c` 起的新 shell 调用，必须导出

  local i="$1" line quoted_line icon
  line="$(cat "${ROFI_TMPDIR}/in.${i}")"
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
      < <(for ((i = 0; i < n; i++)); do printf '%03d\n' "$i"; done)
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
  local image_cmd="$SELECTOR_IMAGE_CMD" icon_map="$SELECTOR_ICON_MAP"

  local selected_row=0
  [[ -n "$selected" && -n "$data" ]] && _list_index_of selected_row "$data" "$selected"

  local -a theme_arg=()
  local result rc=0

  # 没有图标：数据直接交给 rofi，不落临时文件
  if [[ -z "$icon_map" && -z "$image_cmd" ]]; then
    [ -f "$ROFI_MENU_THEME" ] && theme_arg=(-theme "$ROFI_MENU_THEME")
    result=$(printf '%s\n' "$data" | rofi -dmenu "${theme_arg[@]}" -p "$prompt" -selected-row "$selected_row") || return 1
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
  result=$(rofi -dmenu "${theme_arg[@]}" -p "$prompt" -selected-row "$selected_row" < "$rows") || rc=$?
  rm -f "$rows"
  [[ "$rc" -eq 0 ]] || return "$rc"
  printf '%s\n' "$result"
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
# 取一页要的数据：当前值 / 列表 / 图标选项。三个查询互不依赖，一起并行。
# 结果放在 _PICK_* 里（bash 函数只能这样回传多个值）。<命令数组变量名> 用 nameref 传。
_pick_fetch() {
  local -n pick_cmd="$1" # 不能也叫 cmd：与实参同名会变成循环引用
  local tmp="${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}"
  [ -d "$tmp" ] && [ -w "$tmp" ] || tmp="${TMPDIR:-/tmp}"
  _PICK_CURRENT=""
  _PICK_ITEMS=""
  _PICK_ICON_FILE=""
  _PICK_ICON_OPT=()

  local cur_f="$tmp/omakase-pick-cur.$$" list_f="$tmp/omakase-pick-list.$$" icons_f="$tmp/omakase-pick-icons.$$"
  local preview=""
  # 图标只有 rofi 会画：fzf 不取预览，也就不用这次子进程
  local want_icons=0 batch_pid="" batch_rc=0 cur_pid list_pid
  "${pick_cmd[@]}" --current > "$cur_f" 2> /dev/null &
  cur_pid=$!
  "${pick_cmd[@]}" --list > "$list_f" 2> /dev/null &
  list_pid=$!
  if [ "${SELECTOR_UI:-}" = gui ]; then
    want_icons=1
    "${pick_cmd[@]}" --preview all > "$icons_f" 2> /dev/null &
    batch_pid=$!
  fi
  wait "$cur_pid" || true
  wait "$list_pid" || true
  [ -z "$batch_pid" ] || wait "$batch_pid" || batch_rc=$?
  _PICK_CURRENT="$(< "$cur_f")"
  _PICK_ITEMS="$(< "$list_f")"
  rm -f "$cur_f" "$list_f"
  [ "$want_icons" = 1 ] || return 0

  # 批量取数本身失败（例如缺 ImageMagick）：不能当「不支持批量」退回逐行，
  # 那会为每一行重复一次同样的错（通知刷屏）
  if [ "$batch_rc" -ne 0 ]; then
    rm -f "$icons_f"
    return 0
  fi

  if [ -s "$icons_f" ]; then
    _PICK_ICON_FILE="$icons_f"
    _PICK_ICON_OPT=(-I "$icons_f")
  else
    # 命令不支持 `--preview all`（如字体样张要真渲染）：退回逐行 -i，由选择器并行跑
    rm -f "$icons_f"
    printf -v preview '%q ' "${pick_cmd[@]}"
    _PICK_ICON_OPT=(-i "${preview}--preview {}")
  fi
}

# 单选项页：显示当前值，选中就执行 <命令> <选中项>，Esc 退出。
# <命令> 要能响应 --current / --list / --preview <项|all>，切换命令是 <命令> <选中项>。
page_pick() { # <名词> <命令...>
  local what="$1"
  shift
  local -a cmd=("$@")
  # 显式置空：`local x` 只声明不赋值，配 `set -u` 时 `"$x"` 会报未绑定
  local current="" choice=""

  _pick_fetch cmd
  current="$_PICK_CURRENT"

  while true; do
    if ! choice="$(select_ui \
      -p "当前$what：${current:-无}" \
      -d "$_PICK_ITEMS" \
      -s "$current" \
      "${_PICK_ICON_OPT[@]}")" || [ -z "$choice" ]; then
      rm -f "$_PICK_ICON_FILE"
      exit 0
    fi
    "${cmd[@]}" "$choice" || continue
    current="$choice"
  done
}

# 子菜单返回此码表示要退出整个菜单栈；中间层原样传播，入口菜单(--root) 捕获后以 0 退出。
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
