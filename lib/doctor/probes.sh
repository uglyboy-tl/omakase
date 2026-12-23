#!/usr/bin/env bash
# doctor/probes.sh - doctor 自有的跨层只读检查（核心环境 / 占位分区）

import core/path doctor/report

doctor_core_probe() {
  doctor_report_section core '核心与路径'
  local label dir state_home config_dir cache_dir
  path.state_dir state_home
  path.config_dir config_dir
  path.cache_dir cache_dir
  local -a dirs=(
    "OMAKASE_HOME|$OMAKASE_HOME"
    "产物目录|$config_dir"
    "状态目录|$state_home"
    "缓存目录|$cache_dir"
  )
  local item
  for item in "${dirs[@]}"; do
    IFS='|' read -r label dir <<< "$item"
    if [ ! -d "$dir" ]; then
      doctor_bad "core:dir" "$label 不存在：$dir" "mkdir -p \"$dir\"（并检查 XDG_* 环境变量）"
    elif [ ! -w "$dir" ]; then
      doctor_bad "core:dir" "$label 不可写：$dir" "把目录权限/属主改成当前用户可写：$dir"
    else
      doctor_ok "core:dir" "$label  $dir"
    fi
  done
  local tool desc spec
  for spec in "python3|Python 运行时" "systemctl|systemd user 会话" "dbus-send|D-Bus 控制"; do
    IFS='|' read -r tool desc <<< "$spec"
    if command -v "$tool" > /dev/null 2>&1; then
      doctor_ok "core:$tool" "$desc：$tool 可用"
    else
      doctor_bad "core:$tool" "缺少 $desc：$tool" "安装提供 $tool 的软件包后重跑 omakase doctor"
    fi
  done
}

doctor_capabilities_probe() {
  doctor_report_section capabilities '组件能力'
  doctor_note "capabilities" '组件能力与运行态诊断待后续完整梳理接入'
}

doctor_plugins_probe() {
  doctor_report_section plugins '插件与开关'
  doctor_note "plugins" '插件与开关诊断待后续完整梳理接入'
}

doctor_render_probe() {
  doctor_report_section render '主题与渲染'
  doctor_note "render" '主题与渲染诊断待后续完整梳理接入'
}

doctor_wiring_probe() {
  doctor_report_section wiring '菜单接线'
  doctor_note "wiring" '菜单接线诊断待后续完整梳理接入'
}

doctor_artifacts_probe() {
  doctor_report_section artifacts '产物'
  doctor_note "artifacts" '产物诊断待后续完整梳理接入'
}
