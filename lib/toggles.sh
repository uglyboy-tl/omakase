#!/usr/bin/env bash
# toggles.sh - 布尔开关引擎（通用，不含任何具体功能）
#
# 约定：每个开关是 settings/toggles/<key>.sh 下的可执行脚本，子命令见 docs/extending.md：
#   requires | label | default | apply <0|1> [settle]
# 状态文件 $XDG_STATE_HOME/omakase/toggles/<key>（1=开 0=关），无文件时用脚本的 default。

[[ -n "${_TOGGLES_LOADED:-}" ]] && return 0
_TOGGLES_LOADED=1

: "${XDG_STATE_HOME:=$HOME/.local/state}"
# OMAKASE_HOME 由入口脚本 export；被单独 source 时自定位到仓库根
: "${OMAKASE_HOME:=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)}"
export OMAKASE_HOME

TOGGLES_DIR="${TOGGLES_DIR:-$OMAKASE_HOME/settings/toggles}"
TOGGLE_STATE_DIR="${TOGGLE_STATE_DIR:-$XDG_STATE_HOME/omakase/toggles}"

toggle_script() { printf '%s/%s.sh\n' "$TOGGLES_DIR" "$1"; }

toggles_all_keys() {
  local f
  for f in "$TOGGLES_DIR"/*.sh; do
    [ -e "$f" ] || continue
    basename "$f" .sh
  done
}

# 开关声明的外部依赖（可选子命令 `requires`，空格分隔的命令名）
toggle_requires() {
  "$(toggle_script "$1")" requires 2>/dev/null | tr ' ' '\n' | sed '/^$/d'
}

# 依赖齐全的开关才对菜单可见；缺依赖时是「不显示」，不是报错
toggle_available() {
  local dep
  for dep in $(toggle_requires "$1"); do
    command -v "$dep" >/dev/null 2>&1 || return 1
  done
  return 0
}

toggles_keys() {
  local key
  while IFS= read -r key; do
    toggle_available "$key" && printf '%s\n' "$key"
  done < <(toggles_all_keys)
}

# 标签与默认状态是静态属性，缓存起来：菜单每次重绘都要它们，不缓存则每帧 fork 一次脚本。
declare -A _TOGGLE_LABEL_CACHE=() _TOGGLE_DEFAULT_CACHE=()

toggle_label() {
  local key="$1"
  [[ -n "${_TOGGLE_LABEL_CACHE[$key]:-}" ]] ||
    _TOGGLE_LABEL_CACHE["$key"]="$("$(toggle_script "$key")" label 2>/dev/null)"
  printf '%s\n' "${_TOGGLE_LABEL_CACHE[$key]}"
}

toggles_default() {
  local key="$1" d
  if [[ -z "${_TOGGLE_DEFAULT_CACHE[$key]+x}" ]]; then
    d="$("$(toggle_script "$key")" default 2>/dev/null)" || true
    case "$d" in 0 | 1) _TOGGLE_DEFAULT_CACHE["$key"]="$d" ;; *) _TOGGLE_DEFAULT_CACHE["$key"]=1 ;; esac
  fi
  printf '%s\n' "${_TOGGLE_DEFAULT_CACHE[$key]}"
}

# 预热标签/默认值缓存；必须在**父 shell** 里调用：$(toggle_label k) 会把缓存写进子 shell。
toggles_warm_cache() {
  local key label d
  while IFS= read -r key; do
    if [[ -z "${_TOGGLE_LABEL_CACHE[$key]:-}" ]]; then
      label="$("$(toggle_script "$key")" label 2>/dev/null)" || true
      _TOGGLE_LABEL_CACHE["$key"]="$label"
    fi
    if [[ -z "${_TOGGLE_DEFAULT_CACHE[$key]+x}" ]]; then
      d="$("$(toggle_script "$key")" default 2>/dev/null)" || true
      case "$d" in 0 | 1) _TOGGLE_DEFAULT_CACHE["$key"]="$d" ;; *) _TOGGLE_DEFAULT_CACHE["$key"]=1 ;; esac
    fi
  done < <(toggles_keys)
}

# 菜单快照：每行 `<key>\t<标签>\t<状态>`（标签可能含空格/冒号，故用制表符）。
toggles_lines() {
  local key label st state_file
  while IFS= read -r key; do
    label="${_TOGGLE_LABEL_CACHE[$key]:-}"
    [ -n "$label" ] || label="$("$(toggle_script "$key")" label 2>/dev/null)"
    state_file="$TOGGLE_STATE_DIR/$key"
    if [ -f "$state_file" ]; then
      read -r st < "$state_file" || true
    else
      st="${_TOGGLE_DEFAULT_CACHE[$key]:-1}"
    fi
    printf '%s\t%s\t%s\n' "$key" "$label" "$st"
  done < <(toggles_keys)
}

# 当前状态（1=开 0=关）；用 read 而非 $(cat)：菜单每次重绘都逐项问一次，cat 多一次 fork。
toggle_state() {
  local f="$TOGGLE_STATE_DIR/$1" st
  if [ -f "$f" ] && read -r st < "$f" && [ -n "$st" ]; then
    printf '%s\n' "$st"
  else
    toggles_default "$1"
  fi
}

state_mark() { if [ "$1" = 1 ]; then printf '开'; else printf '关'; fi; }

# 套用（不写状态）：<key> <0|1> [settle]
# settle（登录时批量套用）允许失败且不提示：那时组件可能还没起；交互操作则必须报错
toggle_apply() {
  local key="$1" state="$2" settle="${3:-}" output
  if [ -n "$settle" ]; then
    "$(toggle_script "$key")" apply "$state" "$settle" >/dev/null 2>&1 || true
    return 0
  fi
  if ! output="$("$(toggle_script "$key")" apply "$state" 2>&1)"; then
    printf '开关 %s 应用失败：%s\n' "$key" "${output:-无输出}" >&2
    return 1
  fi
}

# 先应用成功再落状态，避免「状态说开了、实际没生效」
toggle_set() {
  local key="$1" state="$2" settle="${3:-}"
  if ! toggle_apply "$key" "$state" ${settle:+"$settle"}; then
    [ -n "$settle" ] || return 1
  fi
  mkdir -p "$TOGGLE_STATE_DIR"
  printf '%s\n' "$state" > "$TOGGLE_STATE_DIR/$key"
}

toggle_flip() {
  local key="$1" cur new
  cur="$(toggle_state "$key")"
  if [ "$cur" = "1" ]; then new=0; else new=1; fi
  toggle_set "$key" "$new" || return 1
  printf '%s\n' "$new"
}

# 按已保存状态套用全部开关：[settle]（启动/重载用，不产生任何提示）
toggles_apply_all() {
  local settle="${1:-}" key
  local -a keys=()
  mapfile -t keys < <(toggles_keys)
  for key in "${keys[@]}"; do
    toggle_apply "$key" "$(toggle_state "$key")" ${settle:+"$settle"}
  done
}
