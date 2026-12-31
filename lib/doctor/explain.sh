#!/usr/bin/env bash
# doctor/explain.sh - 目标探查：能力、插件

import doctor/report config/engine sys/backend

_doctor_explain_component_doctor() { # <component>：把组件的 _doctor check 行转成探查步骤
  local component="$1" kind level msg fix out rc=0
  out="$(sys_backend_call "$component" doctor 2>&1)" || rc=$?
  if [ "$rc" != 0 ]; then
    doctor_step error "检查失败（$component doctor：rc=$rc）：${out:-无输出}"
    return 0
  fi
  while IFS=$'\t' read -r kind level msg fix; do
    [ "$kind" = check ] || continue
    case "$level" in
      ok) doctor_step ok "$msg" ;;
      bad) doctor_step error "$msg" "$fix" ;;
      note) doctor_step warn "$msg" "$fix" ;;
    esac
  done <<< "$out"
}

doctor_explain_capability() { # <component> <label> <key>
  local component="$1" label="$2" key="$3" configured resolved
  omakase_conf_var configured "$key" auto
  doctor_step ok "$label：$key=$configured"
  resolved="$(sys_backend_call "$component" resolve "$configured" 2> /dev/null || true)"
  if [ -z "$resolved" ]; then
    if [ "$configured" = auto ]; then
      doctor_step error "没有可用后端" "候选状态见下"
    else
      doctor_step error "配置值无效或没有可用后端：$configured" "候选状态见下"
    fi
  elif [ "$configured" != auto ] && [ "$resolved" != "$configured" ]; then
    doctor_step warn "配置的 $configured 不可用，运行时回退 $resolved"
  elif [ "$configured" != auto ]; then
    doctor_step ok "选中的后端：$resolved"
  fi
  if sys_backend_call "$component" available; then
    doctor_step ok "$label 当前可用"
  else
    doctor_step error "$label 当前不可用"
  fi
  _doctor_explain_component_doctor "$component"
}

_doctor_explain_plugin_deps() { # <requires> <depends>
  local requires="$1" depends="$2" missing
  if [ -n "$requires" ] && [ "$requires" != - ]; then
    if plugin_deps_missing "$requires"; then
      doctor_step ok "依赖齐全：$requires"
    else
      missing="$_PLUGIN_MISSING"
      doctor_step error "依赖缺失：$missing" "安装提供 $missing 的软件，或换一个候选"
    fi
  fi
  if [ -n "$depends" ] && [ "$depends" != - ]; then
    if plugin_depends_missing "$depends"; then
      doctor_step ok "前置插件齐全：$depends"
    else
      doctor_step error "前置插件缺失：$_PLUGIN_DEPENDS_MISSING"
    fi
  fi
}

_doctor_explain_plugin_toggle() { # <id> <dir>
  local id="$1" dir="$2" expected actual
  if [ ! -e "$dir/toggle" ]; then
    doctor_step ok "无开关"
    return 0
  fi
  if [ ! -x "$dir/toggle" ]; then
    doctor_step error "开关不可执行：toggle"
    return 0
  fi
  if ! plugin_toggle_requires "$dir"; then
    doctor_step error "开关不可用：toggle requires 失败或超时"
    return 0
  fi
  if [ -n "$_PLUGIN_TOGGLE_REQUIRES_OUT" ] && ! plugin_deps_missing "$_PLUGIN_TOGGLE_REQUIRES_OUT"; then
    doctor_step error "开关依赖缺失：$_PLUGIN_MISSING"
  else
    doctor_step ok "开关依赖齐全"
  fi
  _toggle_read_state "$id"
  expected="$_TOGGLE_STATE"
  doctor_step ok "开关期望状态：$expected"
  if [ "$_PLUGIN_TOGGLE_HAS_STATUS" = 1 ]; then
    if actual="$(plugin_toggle_status "$dir")"; then
      if [ "$actual" = "$expected" ]; then
        doctor_step ok "实际状态一致：$actual"
      else
        doctor_step warn "期望 $expected，实际 $actual" "重新应用：omakase plugin toggle $id $expected"
      fi
    else
      doctor_step warn "读不到实际状态（toggle status 失败或超时）"
    fi
  else
    doctor_step ok "开关不支持真实状态查询"
  fi
}

doctor_explain_plugin() { # <id>
  import plugin/registry plugin/validate plugin/toggle plugin/deps
  local id="$1" dir fp name requires depends problems
  if ! plugin_find "$id"; then
    doctor_step error "未知插件：$id" "可用：omakase plugin list"
    return 0
  fi
  dir="$_PLUGIN_DIR"
  fp="$_PLUGIN_FIRST_PARTY"
  plugin_field name
  name="${_PLUGIN_FIELD:--}"
  doctor_step ok "插件 $id（$name）：$dir"
  problems="$(plugin_validate "$id" 2>&1)" || {
    while IFS= read -r line; do
      [ -n "$line" ] && doctor_step error "声明错误：$line"
    done <<< "$problems"
    return 0
  }
  doctor_step ok "声明校验通过"
  if [ "$fp" = 1 ]; then
    doctor_step ok "内置插件（默认启用）"
  elif plugin_enabled "$id"; then
    doctor_step ok "第三方插件已启用"
  else
    doctor_step warn "第三方插件未启用（功能未生效）" "omakase plugin enable $id"
    return 0
  fi
  plugin_field requires
  requires="$_PLUGIN_FIELD"
  plugin_field depends
  depends="$_PLUGIN_FIELD"
  _doctor_explain_plugin_deps "$requires" "$depends"
  _doctor_explain_plugin_toggle "$id" "$dir"
}
