#!/usr/bin/env bash
# ui.sh - 菜单界面后端接口：解析模式/具体后端、加载适配器、统一返回码
# 业务层只调 ui_*；具体软件（rofi/fzf/未来后端）的调用方式留在 backends/。
# shellcheck disable=SC2034  # 统一返回码与 UI_SELECT_* 结果变量由适配器/调用方读取

set -euo pipefail

UI_EXIT_ALL=10
UI_RESET=11

# 当前后端与模式映射：换前端实现在这里改映射并加/改 backends/<name>.sh。
UI_BACKENDS=(rofi fzf)
declare -gA UI_BACKEND_BY_MODE=(
  [gui]=rofi
  [tui]=fzf
)

# 未显式传入时默认 TUI；保留 SELECTOR_UI 环境变量兼容。
: "${SELECTOR_UI:=tui}"
export SELECTOR_UI

UI_BACKEND="${UI_BACKEND:-}"
UI_BACKEND_LOADED=""

_ui_known_backend() {
  local want="$1" name
  for name in "${UI_BACKENDS[@]}"; do
    [ "$name" = "$want" ] && return 0
  done
  return 1
}

_ui_resolve_backend() { # <模式或后端名>，输出具体后端名
  local value="${1:-tui}" mapped
  mapped="${UI_BACKEND_BY_MODE[$value]:-}"
  if [ -n "$mapped" ]; then
    if _ui_known_backend "$mapped"; then
      printf '%s' "$mapped"
      return 0
    fi
    printf 'omakase menu: 模式 %s 映射到未知后端 %s\n' "$value" "$mapped" >&2
    return 1
  fi
  if _ui_known_backend "$value"; then
    printf '%s' "$value"
    return 0
  fi
  printf 'omakase menu: 未知界面后端：%s\n' "$value" >&2
  return 1
}

_ui_load_backend() {
  [ -n "${UI_BACKEND:-}" ] || return 1
  [ "${UI_BACKEND_LOADED:-}" = "$UI_BACKEND" ] && return 0
  _ui_known_backend "$UI_BACKEND" || {
    printf 'omakase menu: 未知界面后端：%s\n' "$UI_BACKEND" >&2
    return 1
  }
  local file="$OMAKASE_HOME/menu/backends/$UI_BACKEND.sh"
  [ -f "$file" ] || {
    printf 'omakase menu: 缺少界面适配器：%s\n' "$file" >&2
    return 1
  }
  # shellcheck source=/dev/null
  source "$file"
  UI_BACKEND_LOADED="$UI_BACKEND"
}

_ui_ensure_backend() {
  if [ -z "${UI_BACKEND:-}" ]; then
    UI_BACKEND="$(_ui_resolve_backend "${SELECTOR_UI:-tui}")" || return 1
  fi
  _ui_load_backend
}

_ui_call_backend() {
  local action="$1" fn
  fn="${UI_BACKEND}_${action}"
  shift
  if ! declare -F "$fn" > /dev/null 2>&1; then
    printf 'omakase menu: 后端 %s 不支持 %s\n' "$UI_BACKEND" "$action" >&2
    return 1
  fi
  "$fn" "$@"
}

ui_add_args() {
  args.add_options "gui" "" "用 GUI 界面（按模式映射，默认 rofi）"
  args.add_options "tui" "" "用终端界面（按模式映射，默认 fzf）"
  local name
  for name in "${UI_BACKENDS[@]}"; do
    args.add_options "$name" "" "直接使用 $name 界面后端"
  done
}

ui_init() {
  local selected="" name mode=""
  for name in "${UI_BACKENDS[@]}"; do
    if args.has "--$name"; then
      selected="$name"
      break
    fi
  done
  if [ -z "$selected" ]; then
    if args.has "--gui"; then
      mode=gui
    elif args.has "--tui"; then
      mode=tui
    elif [ -n "${UI_BACKEND:-}" ]; then
      mode="$UI_BACKEND"
    else
      mode="${SELECTOR_UI:-tui}"
    fi
    selected="$(_ui_resolve_backend "$mode")" || return 1
  fi
  UI_BACKEND="$selected"
  export UI_BACKEND
  _ui_load_backend
}

ui_select() {
  _ui_ensure_backend || return 1
  _ui_call_backend select "$@"
}

ui_show() { # [--prompt <提示>] [--font-size <字号>] [--file <文件> | -- <命令...>]
  local prompt="预览" font_size=12 file="" tmp="" rc=0
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --prompt)
        [ "$#" -ge 2 ] || {
          printf 'ui_show: --prompt 缺少值\n' >&2
          return 1
        }
        prompt="$2"
        shift 2
        ;;
      --font-size)
        [ "$#" -ge 2 ] || {
          printf 'ui_show: --font-size 缺少值\n' >&2
          return 1
        }
        font_size="$2"
        shift 2
        ;;
      --file)
        [ "$#" -ge 2 ] || {
          printf 'ui_show: --file 缺少值\n' >&2
          return 1
        }
        file="$2"
        shift 2
        ;;
      --)
        shift
        break
        ;;
      *) shift ;;
    esac
  done
  if [ -z "$file" ]; then
    [ "$#" -gt 0 ] || {
      printf 'ui_show: 缺少文件或命令\n' >&2
      return 1
    }
    tmp="$(mktemp)"
    "$@" > "$tmp" 2> /dev/null || true
    file="$tmp"
  fi
  if [ -s "$file" ]; then
    if _ui_ensure_backend; then
      _ui_call_backend show "$file" "$prompt" "$font_size" || rc=$?
    else
      rc=1
    fi
  fi
  if [ -n "$tmp" ]; then
    rm -f "$tmp"
  fi
  case "$rc" in
    0) return 0 ;;
    "$UI_EXIT_ALL") return "$UI_EXIT_ALL" ;;
    *)
      printf 'omakase menu: 查看窗启动失败（rc=%s）\n' "$rc" >&2
      return "$rc"
      ;;
  esac
}

ui_run_with_loading() { # <提示> <输出文件> <命令...>
  local prompt="$1" out="$2" pid rc=0 fd tick_dir
  shift 2
  _ui_ensure_backend || return 1
  tick_dir="$(mktemp -d)"
  mkfifo "$tick_dir/tick"
  exec {fd}<> "$tick_dir/tick"
  rm -rf "$tick_dir"
  "$@" > "$out" 2>&1 &
  pid=$!
  _ui_call_backend loading "$prompt" "$pid" "$fd"
  wait "$pid" || rc=$?
  exec {fd}<&-
  return "$rc"
}

ui_supports() {
  _ui_ensure_backend || return 1
  _ui_call_backend supports "$1"
}

ui_format_row() {
  _ui_ensure_backend || return 1
  _ui_call_backend format_row "$@"
}

_ui_parse_select() {
  UI_SELECT_PROMPT="选择" UI_SELECT_HEADER="" UI_SELECT_DATA="" UI_SELECT_SELECTED="" UI_SELECT_RESET=0
  UI_SELECT_HEIGHT="40%" UI_SELECT_IMAGE_CMD="" UI_SELECT_ICON_MAP="" UI_SELECT_PREVIEW_WINDOW="right:60%"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -p | --prompt)
        UI_SELECT_PROMPT="${2:-}"
        shift 2
        ;;
      -h | --header)
        UI_SELECT_HEADER="${2:-}"
        shift 2
        ;;
      -d | --data)
        UI_SELECT_DATA="${2:-}"
        shift 2
        ;;
      -s | --selected)
        UI_SELECT_SELECTED="${2:-}"
        shift 2
        ;;
      -H | --height)
        UI_SELECT_HEIGHT="${2:-}"
        shift 2
        ;;
      -i | --image-cmd)
        UI_SELECT_IMAGE_CMD="${2:-}"
        shift 2
        ;;
      -I | --icon-map)
        UI_SELECT_ICON_MAP="${2:-}"
        shift 2
        ;;
      -W | --preview-window)
        UI_SELECT_PREVIEW_WINDOW="${2:-}"
        shift 2
        ;;
      -r | --reset)
        UI_SELECT_RESET=1
        shift
        ;;
      *) shift ;;
    esac
  done
}

# 通用显示文本列表操作：选择器和页面共用的按下标/内容查行
ui_index_of() { # <输出变量> <列表> <内容>
  local -n __idx_out="$1"
  local __list="$2" __want="$3" __line __n=0
  __idx_out=-1
  while IFS= read -r __line; do
    if [ "$__line" = "$__want" ]; then
      __idx_out="$__n"
      return 0
    fi
    __n=$((__n + 1))
  done <<< "$__list"
}

ui_line_at() { # <输出变量> <列表> <索引>
  local -n __line_out="$1"
  local __list="$2" __want="$3" __line __n=0
  __line_out=""
  while IFS= read -r __line; do
    if [ "$__n" -eq "$__want" ]; then
      __line_out="$__line"
      return 0
    fi
    __n=$((__n + 1))
  done <<< "$__list"
}

_ui_colors_file() {
  omakase ui-theme --colors-file 2> /dev/null || true
}

_ui_tick() { # <fd> <秒>：等一个 tick（沙盒里没有真 sleep 也不空转）
  IFS= read -r -t "$2" -u "$1" _ || true
}
