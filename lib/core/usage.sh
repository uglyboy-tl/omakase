#!/usr/bin/env bash
# core/usage.sh - 帮助渲染：把 args 存下来的文字排成一段 help
#
# 取自 bashlet 的 lib/core/usage.sh（MIT）并简化：不上色、不做 CJK 列宽对齐
#（std/ansi 与 console.align 都没搬）。数据全在 args 的全局里：
#   _ARGS_HELP_OPTIONS / _ARGS_HELP_ARGS / _ARGS_HELP_EXAMPLES / _ARGS_HELP_NOTICES
#   _ARGS_SUBCOMMANDS_DESC / _ARGS_CURRENT_SUBCOMMAND
#
# 入口：args.show_help → usage.show <选项表> <参数表> <示例表> <提示表>

import core/console
import core/array

# 与上游一致的三全局：文件名、显示名（可被 args.name / usage.name.set 覆盖）、描述
_USAGE_SCRIPT_FILENAME="${0##*/}"
_USAGE_SCRIPT_NAME="${SCRIPT_NAME:-$_USAGE_SCRIPT_FILENAME}"
_USAGE_SCRIPT_DESC=""

usage.name.set() { _USAGE_SCRIPT_NAME="$1"; }

usage.description.set() { [[ -n $1 ]] && _USAGE_SCRIPT_DESC="$1"; }

usage.title() {
  local title="$_USAGE_SCRIPT_NAME"
  [[ -n $_ARGS_CURRENT_SUBCOMMAND ]] && title="$title $_ARGS_CURRENT_SUBCOMMAND"
  [[ -n $_USAGE_SCRIPT_DESC ]] && title="$title - $_USAGE_SCRIPT_DESC"
  console.stdout "$title"
}

usage.usage() { # <有子命令> <有选项> <有参数>
  local line
  line="用法: $_USAGE_SCRIPT_NAME"
  [[ -n $_ARGS_CURRENT_SUBCOMMAND ]] && line+=" $_ARGS_CURRENT_SUBCOMMAND"
  ((${1:-0})) && line+=" <子命令>"
  ((${2:-0})) && line+=" [选项]"
  ((${3:-0})) && line+=" [参数]"
  console.stdout "$line"
}

usage.section() {
  console.stdout ""
  console.stdout "$1:"
}

# 把关联数组的键按字典序排进调用方的数组。
# 小表（选项/例子/注意，通常 ≤ 5 条）用纯 bash 插入排序：一次 `$( printf | sort )` 要起
# 两个进程（≈1ms），比排几条还贵；大表（子命令 20+）还是交给 sort——bash 的比较循环
# 每条要十几条命令，条目一多反而亏。
usage.sort_keys() { # <关联数组名> <输出数组名>
  local -n _src="$1"
  local -n _dst="$2"
  [ "${#_src[@]}" -gt 8 ] && {
    mapfile -t _dst < <(printf '%s\n' "${!_src[@]}" | sort)
    return 0
  }
  local i j tmp
  _dst=("${!_src[@]}")
  for ((i = 1; i < ${#_dst[@]}; i++)); do
    tmp="${_dst[$i]}"
    for ((j = i - 1; j >= 0; j--)); do
      [[ ${_dst[$j]} > $tmp ]] || break
      _dst[$((j + 1))]="${_dst[$j]}"
    done
    _dst[$((j + 1))]="$tmp"
  done
}

usage.section.items() { # <关联数组名>：左列按字符数补宽（键都是 ASCII），按名字排序
  local -n items="$1"
  local -i width=0
  local key
  local -a keys=()
  usage.sort_keys "$1" keys
  for key in "${keys[@]}"; do
    (( ${#key} > width )) && width=${#key}
  done
  for key in "${keys[@]}"; do
    printf '  %-*s  %s\n' "$width" "$key" "${items[$key]}"
  done
}

usage.footer() {
  console.stdout ""
  console.stdout "用 '$_USAGE_SCRIPT_NAME <子命令> --help' 看子命令的说明"
}

usage.show() { # <选项表> <参数表> <示例表> <提示表>
  local -n _opts_ref=$1
  local -n _args_ref=$2
  local -n _examples_ref=$3
  local -n _notices_ref=$4
  local _a=${#_ARGS_SUBCOMMANDS_DESC[@]} _b=${#_opts_ref[@]} _c=${#_args_ref[@]}
  local _d=${#_examples_ref[@]} _e=${#_notices_ref[@]}
  local -i has_sub=0 has_opts=0 has_args=0
  ((_b > 0)) && has_opts=1
  ((_c > 0)) && has_args=1
  [[ -z $_ARGS_CURRENT_SUBCOMMAND && $_a -gt 0 ]] && has_sub=1

  console.stdout ""
  usage.title
  console.stdout ""
  usage.usage "$has_sub" "$has_opts" "$has_args"

  [[ -z $_ARGS_CURRENT_SUBCOMMAND && $_a -gt 0 ]] &&
    { usage.section "子命令"; usage.section.items _ARGS_SUBCOMMANDS_DESC; }
  [[ $_b -gt 0 ]] && { usage.section "选项"; usage.section.items "$1"; }
  [[ $_c -gt 0 ]] && { usage.section "参数"; usage.section.items "$2"; }
  [[ $_d -gt 0 ]] && { usage.section "例子"; usage.section.items "$3"; }
  if [[ $_e -gt 0 ]]; then
    # NOTICE 只存文本（键即内容）：排序后逐条输出，顺序固定
    local notice
    local -a notice_list=()
    usage.section "注意"
    usage.sort_keys "$4" notice_list
    for notice in "${notice_list[@]}"; do console.stdout "  $notice"; done
  fi
  [[ -z $_ARGS_CURRENT_SUBCOMMAND ]] && usage.footer
  return 0
}
