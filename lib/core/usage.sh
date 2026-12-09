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

usage.section.items() { # <关联数组名>：左列按字符数补宽（键都是 ASCII），按名字排序
  local -n items="$1"
  local -i width=0
  local key
  local -a keys
  for key in "${!items[@]}"; do
    (( ${#key} > width )) && width=${#key}
  done
  mapfile -t keys < <(printf '%s\n' "${!items[@]}" | sort)
  for key in "${keys[@]}"; do
    printf '  %-*s  %s\n' "$width" "$key" "${items[$key]}"
  done
}

usage.footer() {
  console.stdout ""
  console.stdout "用 '$_USAGE_SCRIPT_NAME <子命令> --help' 看子命令的说明"
}

usage.show() { # <选项表> <参数表> <示例表> <提示表>
  local -i has_sub=0 has_opts=0 has_args=0
  (( $(array.len "$1") > 0 )) && has_opts=1
  (( $(array.len "$2") > 0 )) && has_args=1
  [[ -z $_ARGS_CURRENT_SUBCOMMAND ]] && (( $(array.len _ARGS_SUBCOMMANDS_DESC) > 0 )) && has_sub=1

  console.stdout ""
  usage.title
  console.stdout ""
  usage.usage "$has_sub" "$has_opts" "$has_args"

  [[ -z $_ARGS_CURRENT_SUBCOMMAND ]] && [[ $(array.len _ARGS_SUBCOMMANDS_DESC) -gt 0 ]] &&
    { usage.section "子命令"; usage.section.items _ARGS_SUBCOMMANDS_DESC; }
  [[ $(array.len "$1") -gt 0 ]] && { usage.section "选项"; usage.section.items "$1"; }
  [[ $(array.len "$2") -gt 0 ]] && { usage.section "参数"; usage.section.items "$2"; }
  [[ $(array.len "$3") -gt 0 ]] && { usage.section "例子"; usage.section.items "$3"; }
  if [[ $(array.len "$4") -gt 0 ]]; then
    # NOTICE 只存文本（键即内容）：排序后逐条输出，顺序固定
    local -n notices="$4"
    local notice
    local -a notice_list
    usage.section "注意"
    mapfile -t notice_list < <(printf '%s\n' "${!notices[@]}" | sort)
    for notice in "${notice_list[@]}"; do console.stdout "  $notice"; done
  fi
  [[ -z $_ARGS_CURRENT_SUBCOMMAND ]] && usage.footer
  return 0
}
