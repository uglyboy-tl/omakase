#!/usr/bin/env bash
# doctor/cli.sh - 体检入口：`omakase doctor`（--json 走机器可读输出；deps / artifacts 是子命令）
#
# 各段实现在同目录：report（记录与渲染）、env、config、deps、render、plugin、wiring、media。
# 不在 omakase 每次启动路径上；检查只读系统，不修改任何文件。

_self="$(readlink -f "${BASH_SOURCE[0]}")"
_root="$(readlink -f "${_self%/*}/../..")"
source "${_root}/lib/core/import.sh"

import core/args config/engine doctor/report doctor/config doctor/deps doctor/plugin doctor/env doctor/render doctor/wiring doctor/media \
  plugin/alias plugin/query ui-keys sys/sxhkd version
# themes/ 是独立层：诊断要读它的内部（细粒度查询），只能 source。
source "${_root}/themes/palette.sh"
unset _self _root

doctor() {
  doctor_paths
  doctor_config
  doctor_deps
  doctor_deps_audit
  doctor_features
  doctor_session
  doctor_render_conf
  doctor_plugins
  doctor_state
  doctor_runtime
  doctor_wiring
  doctor_wallpaper
  doctor_screensaver
  doctor_artifacts
  doctor_themes
  doctor_toggles
}

_register() {
  args.name "omakase doctor"
  args.init "分段体检；--json 输出机器可读结果"
  args.add_options "json" "" "输出 JSON（状态 + 消息按分节组织）"
  args.add_options "verbose" "" "人读输出展开全部检查项（含通过项与信息明细）"
  args.add_subcommand deps "组件依赖：一行「<组件>\t<需求>\t<present|missing>」，--missing 只列缺的" deps_cli
  args.add_subcommand artifacts "产物清单：本项目会写入的文件（一行一个绝对路径）" artifacts_cli
}

_doctor_theme_inputs() {
  local family size icon manifest=""
  omakase_conf_var family ui_font_family
  omakase_conf_var size ui_font_size
  omakase_conf_var icon nerd_font
  manifest="$(plugin_theme_manifest)" || manifest=""
  export OMAKASE_THEME_INPUTS_READY=1
  export OMAKASE_THEME_FONT_FAMILY="$family"
  export OMAKASE_THEME_FONT_SIZE="$size"
  export OMAKASE_THEME_FONT_ICON="$icon"
  export OMAKASE_THEME_PLUGIN_MANIFEST="$manifest"
}

main() {
  _register
  _doctor_theme_inputs
  args.process "$@"

  local format=human verbose=0
  args.has "--json" && format=json
  args.has "--verbose" && verbose=1
  render_fonts_load
  _report_begin "$format" "$verbose"
  trap 'rm -f "$_REPORT_FILE"' EXIT
  deps_prepare
  doctor
  _report_finish
  [ "$_REPORT_BAD" -eq 0 ]
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  set -euo pipefail
  main "$@"
fi
