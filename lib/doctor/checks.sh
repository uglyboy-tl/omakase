#!/usr/bin/env bash
# doctor/checks.sh - 默认体检：按功能判断可用性，可用即停，只输出有问题的项

import core/path doctor/report config/engine sys/backend
import doctor/config

_doctor_checks_to_items() { # <id> <domain> <target>：把模块的 check 行（stdin）转成问题项
  local id="$1" domain="$2" target="$3" kind level msg fix
  while IFS=$'\t' read -r kind level msg fix; do
    [ "$kind" = check ] || continue
    case "$level" in
      bad) doctor_error "$id" "$domain" "$target" "$msg" "$fix" ;;
      note) doctor_warn "$id" "$domain" "$target" "$msg" "$fix" ;;
    esac
  done
}

_doctor_run_check() { # <id> <domain> <target> <函数>：异常退出也转成问题项，不当作健康
  local id="$1" domain="$2" target="$3" fn="$4" out rc=0
  out="$("$fn" 2>&1)" || rc=$?
  if [ "$rc" != 0 ]; then
    doctor_error "$id" "$domain" "$target" "检查失败（$fn：rc=$rc）：${out:-无输出}" "查看该模块实现或手动运行对应命令"
    return 0
  fi
  _doctor_checks_to_items "$id" "$domain" "$target" <<< "$out"
}

_doctor_require_tool() { # <工具> <描述> <error|warn>
  local tool="$1" desc="$2" level="$3"
  command -v "$tool" > /dev/null 2>&1 && return 0
  "doctor_$level" "core.tool.$tool" core core "缺少 $desc：$tool" "用包管理器安装提供 $tool 的软件包"
}

doctor_check_core() {
  local label dir state_home config_dir cache_dir item
  path.state_dir state_home
  path.config_dir config_dir
  path.cache_dir cache_dir
  local -a dirs=(
    "配置目录|$config_dir"
    "状态目录|$state_home"
    "缓存目录|$cache_dir"
  )
  for item in "${dirs[@]}"; do
    IFS='|' read -r label dir <<< "$item"
    [ -d "$dir" ] || continue
    [ -w "$dir" ] ||
      doctor_error "core.dir" core core "$label 不可写：$(_shrink_path "$dir")" "把目录权限/属主改成当前用户可写：$dir"
  done
  _doctor_require_tool python3 "Python 运行时" error
  _doctor_require_tool systemctl "systemd user 会话" warn
  _doctor_require_tool dbus-send "D-Bus 控制" warn
}

doctor_check_capabilities() {
  local component label key configured resolved
  while IFS='|' read -r component label key; do
    case "$component" in '' | '#'*) continue ;; esac
    omakase_conf_var configured "$key" auto
    if [ "$configured" != auto ]; then
      resolved="$(sys_backend_call "$component" resolve "$configured" 2> /dev/null || true)"
      if [ -z "$resolved" ]; then
        doctor_error "capability.$component" capability "$component" \
          "$label 配置值无效或没有可用后端：$key=$configured" "探查：omakase doctor $component"
        continue
      fi
      if [ "$resolved" != "$configured" ]; then
        doctor_warn "capability.$component" capability "$component" \
          "$label 配置的 $configured 当前不可用，运行时回退 $resolved" "探查：omakase doctor $component"
      fi
    fi
    if ! sys_backend_call "$component" available; then
      doctor_error "capability.$component" capability "$component" \
        "$label 没有可用后端" "探查：omakase doctor $component"
    fi
  done < <(sys_backend_components)
}

doctor_check_theme() {
  import theme/engine ui-theme
  local theme
  theme="$(theme_current)"
  [ -n "$theme" ] || theme="$(theme_list | head -n 1)"
  if [ -z "$theme" ]; then
    doctor_error theme.theme theme theme "没有可用主题" "检查 $OMAKASE_HOME/themes"
    return
  fi
  if ! theme_dir "$theme"; then
    doctor_error theme.theme theme theme "当前主题不存在：$theme" "omakase ui-theme --list"
    return
  fi
  if ! theme_outputs_current "$theme" 2> /dev/null; then
    doctor_warn theme.outputs theme theme "主题产物缺失或过期（$theme）" "重新渲染：omakase ui-theme $theme"
  fi
}

doctor_check_keys() {
  import sys/sxhkd
  _doctor_run_check "keys.sxhkd" keys keys sys_sxhkd_doctor
}

doctor_check_polybar() {
  import sys/polybar
  _doctor_run_check "polybar.bar" polybar polybar sys_polybar_doctor
}

doctor_check_wallpaper() {
  import ui-wallpaper
  local style current dir
  current="$(wallpaper_current 2> /dev/null || true)"
  style="$current"
  [ -n "$style" ] || style="$(wallpaper_default_style 2> /dev/null || true)"
  if [ -z "$style" ]; then
    doctor_error wallpaper.image wallpaper wallpaper "没有可用的壁纸风格/图片" "初始化子模块：git submodule update --init；或把图片放进 $XDG_CONFIG_HOME/omakase/wallpaper"
    return
  fi
  if ! _wallpaper_style_dir "$style"; then
    doctor_error wallpaper.image wallpaper wallpaper "当前壁纸风格不存在：$style" "omakase ui-wallpaper --list"
    return
  fi
  dir="$REPLY"
  _wallpaper_image "$dir" "$(date +%-H)" ||
    doctor_error wallpaper.image wallpaper wallpaper "壁纸风格 $style 没有任何图片" "补齐 $dir/0.jpg…23.jpg"
}

doctor_check_session() {
  import sys/session
  _doctor_run_check "session.units" session session sys_session_doctor
}

doctor_check_logout() {
  import sys/logout
  _doctor_run_check "logout.logind" logout logout sys_logout_doctor
}

doctor_check_fonts() {
  import sys/font sys/imagemagick
  _doctor_run_check "font.fontconfig" font font sys_font_doctor
  _doctor_run_check "font.imagemagick" font font sys_imagemagick_doctor
}

doctor_check_process() {
  import sys/process
  _doctor_run_check "process.tools" process process sys_process_doctor
}

_doctor_plugin_missing() { # <requires> <depends>：缺失描述写 REPLY
  local requires="$1" depends="$2" missing=""
  [ "$requires" = "-" ] && requires=""
  [ "$depends" = "-" ] && depends=""
  if ! plugin_deps_missing "$requires"; then
    missing="依赖：$_PLUGIN_MISSING"
  fi
  if ! plugin_depends_missing "$depends"; then
    missing="${missing:+$missing；}前置插件：$_PLUGIN_DEPENDS_MISSING"
  fi
  REPLY="$missing"
}

_doctor_check_plugin_toggle() { # <id> <dir>
  local id="$1" dir="$2"
  [ -x "$dir/toggle" ] || return 0
  if ! plugin_toggle_requires "$dir"; then
    doctor_warn "toggle.$id" toggle "plugin $id" \
      "插件 $id 的开关不可用：toggle requires 失败或超时" "探查：omakase doctor plugin $id"
  elif [ -n "$_PLUGIN_TOGGLE_REQUIRES_OUT" ] && ! plugin_deps_missing "$_PLUGIN_TOGGLE_REQUIRES_OUT"; then
    doctor_warn "toggle.$id" toggle "plugin $id" \
      "插件 $id 的开关不可用：缺 $_PLUGIN_MISSING" "探查：omakase doctor plugin $id"
  fi
}

doctor_check_plugins() {
  local id dir fp _alias requires depends _bin name _menu _static
  while IFS=$'\t' read -r id dir fp _alias requires depends _bin name _menu _static; do
    [ -n "$id" ] || continue
    if [ "$fp" != 1 ] && ! plugin_enabled "$id"; then continue; fi
    _doctor_plugin_missing "$requires" "$depends"
    if [ -n "$REPLY" ]; then
      doctor_warn "plugin.$id" plugin "plugin $id" \
        "插件 $id（${name/-/}）不可用：$REPLY" "探查：omakase doctor plugin $id"
      continue
    fi
    _doctor_check_plugin_toggle "$id" "$dir"
  done < <(plugin_scan_dirs)
}

doctor_check_all() {
  import plugin/registry plugin/toggle plugin/deps
  doctor_check_core
  doctor_check_config
  doctor_check_theme
  doctor_check_keys
  doctor_check_polybar
  doctor_check_wallpaper
  doctor_check_session
  doctor_check_logout
  doctor_check_fonts
  doctor_check_process
  doctor_check_capabilities
  doctor_check_plugins
}
