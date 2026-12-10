#!/usr/bin/env bash
# ui-toggle.sh - 布尔开关：引擎（发现/依赖/状态/套用）+ 命令行与选择界面（omakase ui-toggle）

import core/path core/args api/notify/api

TOGGLES_DIR="${TOGGLES_DIR:-$OMAKASE_HOME/lib/sys-toggles}"
TOGGLE_STATE_DIR="${TOGGLE_STATE_DIR:-$(path.state_dir)/toggles}"

toggle_script() {
  case "$1" in '' | */* | *..*) return 1 ;; esac
  printf '%s/%s.sh\n' "$TOGGLES_DIR" "$1"
}

toggle_all_keys() {
  local f
  for f in "$TOGGLES_DIR"/*.sh; do
    [ -e "$f" ] || continue
    basename "$f" .sh
  done
}

# 开关声明的外部依赖（可选子命令 requires，空格分隔的命令名）
toggle_requires() {
  "$(toggle_script "$1")" requires 2> /dev/null | tr ' ' '\n' | sed '/^$/d'
}

# 依赖齐全的开关才对菜单可见；缺依赖时是「不显示」，不是报错
toggle_available() {
  local dep
  for dep in $(toggle_requires "$1"); do
    command -v "$dep" > /dev/null 2>&1 || return 1
  done
  return 0
}

toggle_keys() {
  local key
  while IFS= read -r key; do
    toggle_available "$key" && printf '%s\n' "$key"
  done < <(toggle_all_keys)
}

# 标签与默认状态是静态属性，缓存起来：菜单每次重绘都要它们，不缓存则每帧 fork 一次脚本。
declare -gA _TOGGLE_LABEL_CACHE=() _TOGGLE_DEFAULT_CACHE=()

toggle_label() {
  local key="$1"
  [[ -n "${_TOGGLE_LABEL_CACHE[$key]:-}" ]] ||
    _TOGGLE_LABEL_CACHE["$key"]="$("$(toggle_script "$key")" label 2> /dev/null)"
  printf '%s\n' "${_TOGGLE_LABEL_CACHE[$key]}"
}

toggle_default() {
  local key="$1" d
  if [[ -z "${_TOGGLE_DEFAULT_CACHE[$key]+x}" ]]; then
    d="$("$(toggle_script "$key")" default 2> /dev/null)" || true
    case "$d" in 0 | 1) _TOGGLE_DEFAULT_CACHE["$key"]="$d" ;; *) _TOGGLE_DEFAULT_CACHE["$key"]=1 ;; esac
  fi
  printf '%s\n' "${_TOGGLE_DEFAULT_CACHE[$key]}"
}

# 预热标签/默认值缓存；必须在**父 shell** 里调用：$(toggle_label k) 会把缓存写进子 shell。
toggle_warm_cache() {
  local key label d
  while IFS= read -r key; do
    if [[ -z "${_TOGGLE_LABEL_CACHE[$key]:-}" ]]; then
      label="$("$(toggle_script "$key")" label 2> /dev/null)" || true
      _TOGGLE_LABEL_CACHE["$key"]="$label"
    fi
    if [[ -z "${_TOGGLE_DEFAULT_CACHE[$key]+x}" ]]; then
      d="$("$(toggle_script "$key")" default 2> /dev/null)" || true
      case "$d" in 0 | 1) _TOGGLE_DEFAULT_CACHE["$key"]="$d" ;; *) _TOGGLE_DEFAULT_CACHE["$key"]=1 ;; esac
    fi
  done < <(toggle_keys)
}

# 菜单快照：每行 `<key>\t<标签>\t<状态>`（标签可含空格/冒号，故用制表符）。
toggle_lines() {
  local key label st state_file
  while IFS= read -r key; do
    label="${_TOGGLE_LABEL_CACHE[$key]:-}"
    [ -n "$label" ] || label="$("$(toggle_script "$key")" label 2> /dev/null)"
    state_file="$TOGGLE_STATE_DIR/$key"
    if [ -f "$state_file" ]; then
      read -r st < "$state_file" || true
    else
      st="${_TOGGLE_DEFAULT_CACHE[$key]:-1}"
    fi
    printf '%s\t%s\t%s\n' "$key" "$label" "$st"
  done < <(toggle_keys)
}

# 用 read 而非 $(cat)：菜单每次重绘都逐项问一次，cat 多一次 fork
toggle_state() {
  local f="$TOGGLE_STATE_DIR/$1" st
  if [ -f "$f" ] && read -r st < "$f" && [ -n "$st" ]; then
    printf '%s\n' "$st"
  else
    toggle_default "$1"
  fi
}

state_mark() { if [ "$1" = 1 ]; then printf '开'; else printf '关'; fi; }

# 套用但不写状态；settle（登录时批量套用）允许失败且不提示：那时组件可能还没起
toggle_apply() {
  local key="$1" state="$2" settle="${3:-}" output
  if [ -n "$settle" ]; then
    "$(toggle_script "$key")" apply "$state" "$settle" > /dev/null 2>&1 || true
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
  toggle_apply "$key" "$state" ${settle:+"$settle"} || return 1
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

toggle_apply_all() {
  local settle="${1:-}" key
  local -a keys=()
  mapfile -t keys < <(toggle_keys)
  for key in "${keys[@]}"; do
    toggle_apply "$key" "$(toggle_state "$key")" ${settle:+"$settle"}
  done
}

toggle_rows() {
  local key label state
  while IFS=$'\t' read -r key label state; do
    printf '%s\t%s\t%s\n' "$key" "$label" "$(state_mark "$state")"
  done < <(toggle_lines)
}

toggle_cli_usage() {
  printf '用法: omakase ui-toggle [--list] <键> [0|1]\n\n可用开关:\n' >&2
  toggle_keys | sed 's/^/  /' >&2
  return 1
}

toggle_flip_cli() {
  local key="$1" label new
  [ -x "$(toggle_script "$key")" ] || {
    toggle_cli_usage
    return 1
  }
  label="$(toggle_label "$key")"
  if ! new="$(toggle_flip "$key")"; then
    notify_error "开关 $key 切换失败（原因见上）"
    return 1
  fi
  printf '已%s：%s\n' "$(state_mark "$new" | sed 's/开/开启/; s/关/关闭/')" "$label"
}

toggle_set_cli() {
  local key="$1" state="$2"
  [ -x "$(toggle_script "$key")" ] || {
    toggle_cli_usage
    return 1
  }
  case "$state" in 0 | 1) ;; *)
    toggle_cli_usage
    return 1
    ;;
  esac
  toggle_set "$key" "$state"
  printf '%s = %s\n' "$key" "$state"
}

toggle_cli() {
  args.init "开关：--list 列出、给键翻转、给 0|1 设值"
  args.add_options "list" "l" "列出全部开关与状态"
  args.add_options "ARG" "键 [0|1]" "开关键；第二个参数不给则翻转"
  args.process "$@"
  # shellcheck disable=SC2155 # nameref 拆两句会变成给目标赋值
  declare -n pos=$(args.args)
  if args.has "-l" "--list"; then
    toggle_warm_cache
    toggle_rows
    return 0
  fi
  case "${#pos[@]}" in
    1) toggle_flip_cli "${pos[0]}" ;;
    2) toggle_set_cli "${pos[0]}" "${pos[1]}" ;;
    *) toggle_cli_usage ;;
  esac
}
