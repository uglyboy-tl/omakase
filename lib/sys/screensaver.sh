#!/usr/bin/env bash
# sys/screensaver.sh - 屏保后端协议：locker 预设解析、doctor 与 Python 服务查询

_self="${BASH_SOURCE[0]}"
if [ -z "${OMAKASE_HOME:-}" ]; then
  OMAKASE_HOME="${_self%/lib/sys/*}"
  export OMAKASE_HOME
fi
source "${_self%/*}/../core/import.sh"
unset _self
import config/engine

declare -gA LOCKER_PRESETS=(
  [i3lock]='i3lock -n'
  [slock]='slock'
  [xsecurelock]='xsecurelock'
  [betterlockscreen]='betterlockscreen -l'
)
LOCKER_PRESET_ORDER=(i3lock slock xsecurelock betterlockscreen)

_screensaver_locker_available() { # <预设名>
  local name="${1:-}" cmd
  [ -n "$name" ] || return 1
  cmd="${LOCKER_PRESETS[$name]:-}"
  [ -n "$cmd" ] || return 1
  command -v "${cmd%% *}" > /dev/null 2>&1
}

_screensaver_locker_known() { # <配置值>
  local value="${1:-}" preset
  case "$value" in auto | none) return 0 ;; esac
  for preset in "${LOCKER_PRESET_ORDER[@]}"; do
    [ "$value" = "$preset" ] && return 0
  done
  return 1
}

_screensaver_locker_auto() { # 命中时写 _SYS_BACKEND_RESOLVED，返回 0
  local name
  if [ -n "${OMAKASE_LOCKER_CMD:-}" ]; then
    _SYS_BACKEND_RESOLVED=custom
    return 0
  fi
  for name in "${LOCKER_PRESET_ORDER[@]}"; do
    if _screensaver_locker_available "$name"; then
      _SYS_BACKEND_RESOLVED="$name"
      return 0
    fi
  done
  _SYS_BACKEND_RESOLVED=""
  return 1
}

_screensaver_locker_error_invalid() { # <配置值>：写 _SCREENSAVER_ERR
  local value="${1:-}"
  printf -v _SCREENSAVER_ERR 'locker_backend 只能是 auto none %s：%s' \
    "${LOCKER_PRESET_ORDER[*]}" "${value:-空}"
}

_screensaver_locker_resolve() { # <配置值>：结果写 _SYS_BACKEND_RESOLVED，失败写 _SCREENSAVER_ERR
  local value="${1:-}" slash
  _SYS_BACKEND_RESOLVED=""
  _SCREENSAVER_ERR=""
  case "$value" in
    none)
      _SYS_BACKEND_RESOLVED=none
      return 0
      ;;
    auto)
      if _screensaver_locker_auto; then return 0; fi
      local IFS=/
      slash="${LOCKER_PRESET_ORDER[*]}"
      _SCREENSAVER_ERR="locker_backend 无可用后端：$slash"
      return 1
      ;;
  esac
  if _screensaver_locker_available "$value"; then
    _SYS_BACKEND_RESOLVED="$value"
    return 0
  fi
  if _screensaver_locker_auto; then return 0; fi
  _SCREENSAVER_ERR="locker_backend $value 不可用，且无可回退后端"
  return 1
}

_sys_screensaver_resolve() { # [--choices] [value]
  if [ "${1:-}" = --choices ]; then
    printf 'none\n'
    local name
    for name in "${LOCKER_PRESET_ORDER[@]}"; do
      _screensaver_locker_available "$name" && printf '%s\n' "$name"
    done
    return 0
  fi
  local value="auto"
  [ "$#" -gt 0 ] && value="$1"
  if ! _screensaver_locker_known "$value"; then
    _screensaver_locker_error_invalid "$value"
    printf '%s\n' "$_SCREENSAVER_ERR" >&2
    return 1
  fi
  if ! _screensaver_locker_resolve "$value"; then
    printf '%s\n' "$_SCREENSAVER_ERR" >&2
    return 1
  fi
  printf '%s\n' "$_SYS_BACKEND_RESOLVED"
}

_screensaver_locker_command() { # [配置值]：输出最终可执行命令
  local value="${1:-auto}"
  [ -n "$value" ] || value=auto
  if ! _screensaver_locker_known "$value"; then
    printf '未知的锁屏后端：%s（可选：auto none %s）\n' \
      "$value" "${LOCKER_PRESET_ORDER[*]}" >&2
    return 1
  fi
  _screensaver_locker_resolve "$value" || return 0
  case "$_SYS_BACKEND_RESOLVED" in
    none) ;;
    custom) printf '%s' "${OMAKASE_LOCKER_CMD:-}" ;;
    *) printf '%s' "${LOCKER_PRESETS[$_SYS_BACKEND_RESOLVED]:-}" ;;
  esac
  return 0
}

_sys_screensaver_doctor() {
  printf 'dep\tsys/screensaver\tbad\tlib:Xss\t空闲检测（libXss）\n'
  printf 'dep\tsys/screensaver\tbad\tpy:dbus\t屏保 D-Bus 服务（python3-dbus）\n'
  printf 'dep\tsys/screensaver\tbad\tpy:gi\tGLib 主循环（python3-gi）\n'
  printf 'dep\tsys/screensaver\tnote\tcmd:feh\t屏保图片轮播\n'
  printf 'dep\tsys/screensaver\tnote\tcmd:xset\t黑屏 / DPMS 控制\n'

  local configured lock_idle
  omakase_conf_var configured locker_backend auto
  if ! _screensaver_locker_known "$configured"; then
    _screensaver_locker_error_invalid "$configured"
    printf 'check\tbad\t%s\t改成可用值（omakase backend locker 查看）\n' "$_SCREENSAVER_ERR"
    return 0
  fi
  omakase_conf_var lock_idle lock_idle_seconds 0
  case "$lock_idle" in '' | *[!0-9]*) lock_idle=0 ;; esac
  if [ "$configured" = none ]; then
    [ "$lock_idle" -gt 0 ] &&
      printf 'check\tnote\tlock_idle_seconds 已开但 locker_backend=none：到点只会出无认证遮罩\t\n'
    return 0
  fi
  if ! _screensaver_locker_resolve "$configured"; then
    printf 'check\tbad\t%s\t安装缺失命令或调整 locker_backend（omakase backend locker 查看）\n' \
      "$_SCREENSAVER_ERR"
    [ "$lock_idle" -gt 0 ] &&
      printf 'check\tnote\tlock_idle_seconds 已开但无可用锁屏器：到点只会出无认证遮罩\t\n'
    return 0
  fi
  if [ "$configured" != auto ] && [ "$_SYS_BACKEND_RESOLVED" != "$configured" ]; then
    printf 'check\tnote\tlocker_backend=%s 当前不可用，运行时回退 %s\t安装缺失命令或恢复默认 auto（omakase backend locker 查看）\n' \
      "$configured" "$_SYS_BACKEND_RESOLVED"
  fi
  return 0
}

sys_screensaver_backend() { # resolve [--choices] [value] | doctor | locker-command [value]
  local action="${1:-}"
  shift || true
  case "$action" in
    resolve) _sys_screensaver_resolve "$@" ;;
    doctor) _sys_screensaver_doctor ;;
    locker-command) _screensaver_locker_command "$@" ;;
    *)
      printf 'sys/screensaver: 无效后端协议调用\n' >&2
      return 1
      ;;
  esac
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  sys_screensaver_backend "$@"
fi
