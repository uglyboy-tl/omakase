#!/usr/bin/env bash
# doctor/cli.sh - 体检入口：`omakase doctor`（--json 机器可读；deps / artifacts 是查询子命令）
#
# 框架：分节注册表 → 各检查函数向 report 写统一 finding → report 渲染。

_self="$(readlink -f "${BASH_SOURCE[0]}")"
_root="$(readlink -f "${_self%/*}/../..")"
source "${_root}/lib/core/import.sh"

import core/args version doctor/report doctor/probes doctor/config doctor/deps doctor/artifacts
unset _self _root

DOCTOR_SECTIONS=(
  'core|核心与路径|doctor_core_probe'
  'config|配置|doctor_config'
  'capabilities|组件能力|doctor_capabilities_probe'
  'plugins|插件与开关|doctor_plugins_probe'
  'render|主题与渲染|doctor_render_probe'
  'wiring|菜单接线|doctor_wiring_probe'
  'artifacts|产物|doctor_artifacts_probe'
)

doctor_run() {
  local entry key label probe
  for entry in "${DOCTOR_SECTIONS[@]}"; do
    IFS='|' read -r key label probe <<< "$entry"
    doctor_report_section "$key" "$label"
    "$probe"
  done
}

_register() {
  args.name "omakase doctor"
  args.init "只读体检；--json 输出结构化结果"
  args.add_options "json" "" "输出 JSON（状态 + 诊断项按分节组织）"
  args.add_options "verbose" "" "人读输出展开全部检查项（含通过项）"
  args.add_subcommand deps "组件依赖：一行「<组件>\t<需求>\t<present|missing>」，--missing 只列缺的" deps_cli
  args.add_subcommand artifacts "产物清单：本项目会写入的文件（一行一个绝对路径）" artifacts_cli
}

main() {
  _register
  args.process "$@"

  local format=human verbose=0
  args.has "--json" && format=json
  args.has "--verbose" && verbose=1
  doctor_report_begin "$format" "$verbose"
  doctor_report_title "omakase $(version_read)"
  doctor_run
  doctor_report_finish
  [ "$_DOCTOR_BAD" -eq 0 ]
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  set -euo pipefail
  main "$@"
fi
