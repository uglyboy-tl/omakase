#!/usr/bin/env bash
# doctor/cli.sh - 体检入口：`omakase doctor` 体检；`omakase doctor <子命令>` 目标探查

_self="$(readlink -f "${BASH_SOURCE[0]}")"
_root="$(readlink -f "${_self%/*}/../..")"
source "${_root}/lib/core/import.sh"

import core/args version doctor/report sys/backend
unset _self _root

_doctor_format_from_args() { # 读取当前子命令解析结果里的 --json
  if args.has "--json"; then printf 'json\n'; else printf 'human\n'; fi
}

_doctor_capability_cli() {
  local component="${_ARGS_CURRENT_SUBCOMMAND}" row label key
  row="$(_sys_backend_find_component "$component")" || return 1
  IFS='|' read -r _ label key <<< "$row"
  args.init "探查${label}：逐个检查候选后端"
  args.add_options "json" "" "输出 JSON"
  args.process "$@"

  import doctor/explain
  doctor_report_begin "$(_doctor_format_from_args)" explain "$component"
  doctor_report_title "$(version_read)"
  doctor_explain_capability "$component" "$label" "$key"
  doctor_report_finish
  [ "$_DOCTOR_ERROR" -eq 0 ]
}

_doctor_plugin_cli() {
  args.init "探查插件：omakase doctor plugin <插件 id>"
  args.add_options "json" "" "输出 JSON"
  args.add_options "ARG" "插件 id" "要探查的插件"
  args.process "$@"

  local _args_name
  args.args _args_name
  declare -n pos="$_args_name"
  if [ "${#pos[@]}" -ne 1 ]; then
    printf '用法：omakase doctor plugin <插件 id>\n' >&2
    return 1
  fi

  import doctor/explain
  doctor_report_begin "$(_doctor_format_from_args)" explain "plugin ${pos[0]}"
  doctor_report_title "$(version_read)"
  doctor_explain_plugin "${pos[0]}"
  doctor_report_finish
  [ "$_DOCTOR_ERROR" -eq 0 ]
}

_register() {
  args.name "omakase doctor"
  args.init "只读体检；给能力/插件子命令时深入探查；--json 输出结构化结果"
  args.add_options "json" "" "输出 JSON"
  local component label key
  while IFS='|' read -r component label key; do
    case "$component" in '' | '#'*) continue ;; esac
    args.add_subcommand "$component" "探查${label}（逐个检查候选后端）" _doctor_capability_cli
  done < <(sys_backend_components)
  args.add_subcommand plugin "探查插件：omakase doctor plugin <插件 id>" _doctor_plugin_cli
}

main() {
  _register
  args.process "$@" # 命中子命令会 exit

  local format
  format="$(_doctor_format_from_args)"
  import doctor/checks
  doctor_report_begin "$format" check
  doctor_report_title "$(version_read)"
  doctor_check_all
  doctor_report_finish
  [ "$_DOCTOR_ERROR" -eq 0 ]
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  set -euo pipefail
  main "$@"
fi
