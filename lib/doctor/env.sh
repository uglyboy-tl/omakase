#!/usr/bin/env bash
# doctor/env.sh - 路径 / 后端 / 会话 / 运行期

import core/path config/engine version doctor/report doctor/deps sys/volume sys/brightness sys/protocol

# systemd user unit 的某个属性；unit 不存在时为空
_unit_field() { systemctl --user show "$1" -p "$2" --value 2> /dev/null || true; }

doctor_paths() {
  local state_home config_dir cache_dir label dir
  path.state_dir state_home
  path.config_dir config_dir
  path.cache_dir cache_dir
  _report_title "omakase $(version_read)"
  _report_section 路径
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
      _bad "$label 不存在：$dir" "mkdir -p \"$dir\"（并检查 XDG_* 环境变量）"
    elif [ ! -w "$dir" ]; then
      _bad "$label 不可写：$dir" "把目录权限/属主改成当前用户可写：$dir"
    else
      _ok "$label  $dir"
    fi
  done
  if [ -f "$state_home/theme/current" ]; then
    local theme
    theme="$(cat "$state_home/theme/current" 2> /dev/null)"
    if theme_dir "$theme"; then
      _ok "当前主题  $theme"
    else
      _bad "当前主题  $theme（主题已不存在）" "omakase ui-theme <现有主题>（omakase ui-theme --list 查看）"
    fi
  else
    _note "当前主题  未设置（跑一次 \`omakase ui-theme\`）"
  fi
}

doctor_features() {
  local found="" cand owner file
  _report_section '功能与后端'
  for cand in ghostty alacritty x-terminal-emulator xterm; do
    if command -v "$cand" > /dev/null 2>&1; then
      found="$cand"
      break
    fi
  done
  if [ -n "$found" ]; then _ok "终端：可用的有 $found"; else _note "终端：没有可用终端"; fi

  while IFS=$'\t' read -r owner file; do
    case "$owner" in core | wallpaper/*) continue ;; esac
    if [ "$file" = "-" ]; then
      deps_owner_check "$owner"
    else
      requires_check "$file" "$owner"
    fi
    if [ "$?" = 0 ]; then
      if [ -n "$REQUIRES_OPTIONAL_MISSING" ]; then
        _note "$owner 依赖满足，可启用（可选缺：$REQUIRES_OPTIONAL_MISSING）"
      else
        _ok "$owner 依赖满足，可启用"
      fi
    else
      _note "$owner 不可启用：缺 $REQUIRES_MISSING（omakase doctor deps --missing 查看）"
    fi
  done < <(_deps_descriptor_owners)
}

doctor_session() {
  _report_section 会话
  if systemctl --user show-environment 2> /dev/null | grep -q '^DISPLAY='; then
    _ok "user 环境里有 DISPLAY"
  else
    _bad "user 环境里没有 DISPLAY：session / 屏保 / sxhkd 会空转" "会话启动脚本里 systemctl --user import-environment DISPLAY XAUTHORITY，然后重新登录或重启相关 unit"
    _detail "     修法：会话启动脚本里 \`systemctl --user import-environment DISPLAY XAUTHORITY\`"
  fi
  local linger unit state result
  linger="$(loginctl show-user "$(id -un)" -p Linger --value 2> /dev/null || printf 'no')"
  for unit in omakase-session.service omakase-session-watch.service omakase-screensaver.service omakase-sxhkd.service; do
    if [ "$unit" = omakase-session-watch.service ] && [ "$linger" != yes ]; then
      _ok "$unit（linger=no，不需要）"
      continue
    fi
    state="$(_unit_field "$unit" ActiveState)"
    if [ "$state" = active ]; then
      _ok "$unit"
      continue
    fi
    result="$(_unit_field "$unit" Result)"
    # 屏保服务在别人服务时自行退出（exec-condition 或被 gate 拦下后 exit 0），不算失败
    if [ "$unit" = omakase-screensaver.service ] &&
      { [ "$result" = exec-condition ] || [ "$result" = success ]; }; then
      _note "$unit（已让位给系统屏保）"
      continue
    fi
    _bad "$unit（${state:-not-found}${result:+，上次结果 $result}）" "systemctl --user status $unit；journalctl --user -u $unit 查原因，修复后 systemctl --user restart $unit"
    _detail "     systemctl --user status $unit / journalctl --user -u $unit"
  done
}

doctor_runtime() {
  local osd_value osd_resolved
  _report_section 运行期
  if pgrep -x polybar > /dev/null 2>&1; then
    _ok "polybar 在跑"
  else
    _note "polybar 没在跑（ui-polybar-popup 会退回默认定位）"
  fi
  omakase_conf_var osd_value osd_backend auto
  osd_resolved="$(sys_protocol_call notify resolve "$osd_value" 2> /dev/null || true)"
  if [ "$osd_resolved" = dunst ] && command -v dunst > /dev/null 2>&1; then
    if pgrep -x dunst > /dev/null 2>&1; then
      _ok "dunst 在跑"
    else
      _note "dunst 没在跑（notify / OSD 只会落 stdout）"
    fi
  fi
  if volume_probe; then
    _ok "音量后端可读：$VOLUME_BACKEND"
  elif [ -z "${REQUIRES_MISSING:-}" ]; then
    _note "音量后端命令在但读不出当前音量（检查音频服务或默认 sink）"
  fi
  if brightness_read; then
    _ok "亮度后端可读：$BRIGHTNESS_BACKEND"
  elif [ -z "${REQUIRES_MISSING:-}" ]; then
    _note "亮度后端命令在但读不出当前亮度（检查显示器权限、ddc_display 或驱动）"
  fi
}
