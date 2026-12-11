#!/usr/bin/env bash
# plugin/toggle.sh - 开关面：目录里有可执行的 toggle 就是一个开关
# 契约: toggle requires（依赖，空格分隔，a|b 择一） | toggle <0|1> [settle]

import plugin/scan
import plugin/run

# 状态：<id>.toggle 一行 0/1，没有文件就是关
PLUGIN_TOGGLE_DIR="${PLUGIN_TOGGLE_DIR:-$(path.state_dir)/plugins}"

plugin_toggle_file() { # <id>
  local dir
  dir="$(plugin_dir "$1")" || return 1
  [ -x "$dir/toggle" ] || return 1
  printf '%s/toggle\n' "$dir"
}

plugin_toggle_deps() { # <id>：跑不通返回非 0，与「没有依赖」区分开
  local f out
  f="$(plugin_toggle_file "$1")" || return 1
  out="$("$f" requires < /dev/null 2> /dev/null)" || return 1
  printf '%s\n' "$out"
}

plugin_toggle_missing() { # <id>：一行一个，组内 a|b 任一即可
  local deps dep ok
  local -a deps_all=() alts=()
  if ! deps="$(plugin_toggle_deps "$1")"; then
    printf '%s\n' 'requires 跑不通'
    return 0
  fi
  [ -n "$deps" ] || return 0
  read -r -a deps_all <<< "$deps"
  for dep in "${deps_all[@]}"; do
    ok=""
    IFS='|' read -r -a alts <<< "$dep"
    for alt in "${alts[@]}"; do
      command -v "$alt" > /dev/null 2>&1 && {
        ok=1
        break
      }
    done
    [ -n "$ok" ] || printf '%s\n' "$dep"
  done
}

plugin_toggle_state() { # <id>
  local f st
  plugin_id_valid "$1" || {
    printf '0\n'
    return 0
  }
  f="$PLUGIN_TOGGLE_DIR/$1.toggle"
  if [ -f "$f" ] && read -r st < "$f" && [ "$st" = 1 ]; then
    printf '1\n'
  else
    printf '0\n'
  fi
}

# 关永远放行；开之前查启用与依赖，脚本返回 0 才落状态
plugin_toggle_set() { # <id> <0|1> [settle]
  local id="$1" state="$2" settle="${3:-}" f dir missing out
  case "$state" in 0 | 1) ;;
    *)
      printf '开关 %s 只能设 0 或 1\n' "$id" >&2
      return 1
      ;;
  esac
  if ! f="$(plugin_toggle_file "$id")"; then
    if ! dir="$(plugin_dir "$id")"; then
      printf '未知插件：%s\n' "$id" >&2
    else
      printf '%s 不是开关（%s 里没有可执行的 toggle）\n' "$id" "$dir" >&2
    fi
    return 1
  fi
  if [ "$state" = 1 ]; then
    plugin_ready "$id" || return 1
    missing="$(plugin_toggle_missing "$id")"
    if [ -n "$missing" ]; then
      printf '开关 %s 缺依赖：%s\n' "$id" "$(printf '%s' "$missing" | tr '\n' ' ')" >&2
      return 1
    fi
  fi
  if ! out="$("$f" "$state" ${settle:+"$settle"} 2>&1)"; then
    printf '开关 %s 应用失败：%s\n' "$id" "${out:-无输出}" >&2
    return 1
  fi
  mkdir -p "$PLUGIN_TOGGLE_DIR"
  printf '%s\n' "$state" > "$PLUGIN_TOGGLE_DIR/$id.toggle"
}

plugin_toggle_flip() { # <id>
  if [ "$(plugin_toggle_state "$1")" = 1 ]; then
    plugin_toggle_set "$1" 0
  else
    plugin_toggle_set "$1" 1
  fi
}

plugin_toggle_ids() {
  local id
  while IFS= read -r id; do
    plugin_toggle_file "$id" > /dev/null && printf '%s\n' "$id"
  done < <(plugin_ids)
}

# 缺依赖的开关列出来也没法开，菜单与 --list 直接不给
plugin_toggle_rows() { # id<TAB>名称<TAB>0|1
  local id
  while IFS= read -r id; do
    [ -z "$(plugin_toggle_missing "$id")" ] || continue
    printf '%s\t%s\t%s\n' "$id" "$(plugin_field "$id" name)" "$(plugin_toggle_state "$id")"
  done < <(plugin_toggle_ids)
}

state_mark() { if [ "$1" = 1 ]; then printf '开'; else printf '关'; fi; }

# 登录时把状态为 1 的开关重放一遍：那次会话里后端可能还没起来
plugin_toggle_apply_all() { # [settle]
  local settle="${1:-}" id
  while IFS= read -r id; do
    [ "$(plugin_toggle_state "$id")" = 1 ] || continue
    plugin_toggle_set "$id" 1 ${settle:+"$settle"} > /dev/null 2>&1 || true
  done < <(plugin_toggle_ids)
}

plugin_toggle_cli() {
  args.init "开关：--list 列出、--apply-all [settle] 重放、给 id [0|1] 翻转或设值"
  args.add_options "list" "l" "列出全部开关与状态"
  args.add_options "apply-all" "" "把所有状态为 1 的开关重放一遍（登录时用）"
  args.add_options "ARG" "<id> [0|1]" "开关 id；第二个参数不给则翻转"
  args.process "$@"
  # shellcheck disable=SC2155 # nameref 拆两句会变成给目标赋值
  declare -n pos=$(args.args)
  if args.has "-l" "--list"; then
    plugin_toggle_rows
    return 0
  fi
  if args.has "--apply-all"; then
    plugin_toggle_apply_all "${pos[0]:-}"
    return 0
  fi
  case "${#pos[@]}" in
    1) plugin_toggle_flip "${pos[0]}" ;;
    2) plugin_toggle_set "${pos[0]}" "${pos[1]}" ;;
    *)
      printf '用法: omakase plugin toggle [--list|--apply-all [settle]] | <id> [0|1]\n' >&2
      return 1
      ;;
  esac
}
