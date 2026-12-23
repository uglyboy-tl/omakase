#!/usr/bin/env bash
# shellcheck disable=SC2034  # 结果变量由 API / service / doctor 读取
# sys/locker.sh - 锁屏后端选择与锁屏命令解析（纯能力，无 CLI）
# 兜底是 none：任何动作不需要响应；available 只看当前屏保是不是 omakase 自带服务。

import config/engine sys/backend_utils

declare -gA LOCKER_PRESETS=(
  [i3lock]='i3lock -n'
  [slock]='slock'
  [xsecurelock]='xsecurelock'
  [betterlockscreen]='betterlockscreen -l'
)
LOCKER_BACKEND_CANDIDATES=(i3lock slock xsecurelock betterlockscreen none)

LOCKER_BACKEND=""
LOCKER_ERROR=""

_locker_backend_available() { # <预设名>：none 是恒可用兜底
  local name="${1:-}" cmd
  if [ "$name" = none ]; then return 0; fi
  [ -n "$name" ] || return 1
  cmd="${LOCKER_PRESETS[$name]:-}"
  [ -n "$cmd" ] || return 1
  command -v "${cmd%% *}" > /dev/null 2>&1
}

_locker_backend_known() { # <配置值>
  local value="${1:-}" preset
  case "$value" in auto | none) return 0 ;; esac
  for preset in "${LOCKER_BACKEND_CANDIDATES[@]}"; do
    [ "$value" = "$preset" ] && return 0
  done
  return 1
}

_locker_own_screensaver_running() { # 当前屏保提供方是不是我们自己的 omakase-screensaver
  command -v systemctl > /dev/null 2>&1 &&
    systemctl --user is-active --quiet omakase-screensaver.service 2> /dev/null
}

_locker_backend_pick() { # <configured>：结果写 REPLY（none/custom/预设）
  local configured="${1:-auto}" b
  if [ "$configured" = none ]; then
    REPLY=none
    return 0
  fi
  if [ "$configured" != auto ] && sys_backend_is_known "$configured" "${LOCKER_BACKEND_CANDIDATES[@]}" &&
    _locker_backend_available "$configured"; then
    REPLY="$configured"
    return 0
  fi
  if [ -n "${OMAKASE_LOCKER_CMD:-}" ]; then
    REPLY=custom
    return 0
  fi
  for b in "${LOCKER_BACKEND_CANDIDATES[@]}"; do
    _locker_backend_available "$b" || continue
    REPLY="$b"
    return 0
  done
  REPLY=none
}

_locker_backend_auto() { # none 恒可用，选择不会失败
  local configured
  LOCKER_ERROR=""
  omakase_conf_var configured locker_backend auto
  _locker_backend_pick "$configured"
  LOCKER_BACKEND="$REPLY"
}

sys_locker_backend_available() {
  LOCKER_ERROR=""
  if ! _locker_own_screensaver_running; then
    LOCKER_ERROR="锁屏后端不可用：当前屏保服务不是 omakase-screensaver"
    return 1
  fi
}

sys_locker_backend_choices() {
  sys_backend_choices_emit _locker_backend_available "${LOCKER_BACKEND_CANDIDATES[@]}"
}

sys_locker_backend_resolve() { # <value>：结果写 REPLY
  local value="${1:-auto}"
  LOCKER_ERROR=""
  if ! _locker_backend_known "$value"; then
    LOCKER_ERROR="locker_backend 只能是 auto ${LOCKER_BACKEND_CANDIDATES[*]}：${value:-空}"
    printf '%s\n' "$LOCKER_ERROR" >&2
    return 1
  fi
  if [ "$value" = none ]; then
    REPLY=none
    LOCKER_BACKEND=none
    return 0
  fi
  if [ "$value" != auto ] && _locker_backend_available "$value"; then
    REPLY="$value"
    LOCKER_BACKEND="$value"
    return 0
  fi
  _locker_backend_pick "$value"
  LOCKER_BACKEND="$REPLY"
}

_locker_backend_doctor() { # <backend>
  local lock_idle
  omakase_conf_var lock_idle lock_idle_seconds 0
  case "$lock_idle" in '' | *[!0-9]*) lock_idle=0 ;; esac
  case "$1" in
    none)
      printf 'check\tok\t锁屏后端 none（不启用外部锁屏）\t\n'
      [ "$lock_idle" -gt 0 ] &&
        printf 'check\tnote\tlock_idle_seconds 已开但 locker_backend=none：到点只会出无认证遮罩\t\n'
      ;;
    *)
      printf 'check\tok\t锁屏后端 %s 可用（%s）\t\n' "$1" "${LOCKER_PRESETS[$1]}"
      ;;
  esac
}

sys_locker_backend_doctor() {
  local configured b resolved lock_idle
  omakase_conf_var lock_idle lock_idle_seconds 0
  case "$lock_idle" in '' | *[!0-9]*) lock_idle=0 ;; esac
  while IFS= read -r b; do
    [ -n "$b" ] || continue
    _locker_backend_doctor "$b"
  done < <(sys_locker_backend_choices)

  omakase_conf_var configured locker_backend auto
  if ! _locker_backend_known "$configured"; then
    printf 'check\tbad\tlocker_backend 只能是 auto %s：%s\t改成可用值（omakase sys-backend --list locker 查看）\n' \
      "${LOCKER_BACKEND_CANDIDATES[*]}" "$configured"
    return 0
  fi
  if [ "$configured" = none ]; then
    return 0
  fi
  _locker_backend_pick "$configured"
  resolved="$REPLY"
  if [ "$resolved" = none ]; then
    if [ "$configured" != auto ]; then
      printf 'check\tnote\tlocker_backend=%s 当前不可用，运行时回退 none（无认证遮罩）\t安装缺失命令或恢复默认 auto（omakase sys-backend --list locker 查看）\n' \
        "$configured"
    fi
    [ "$lock_idle" -gt 0 ] &&
      printf 'check\tnote\tlock_idle_seconds 已开但无可用锁屏器：到点只会出无认证遮罩\t\n'
    return 0
  fi
  if [ "$configured" != auto ] && [ "$resolved" != "$configured" ]; then
    printf 'check\tnote\tlocker_backend=%s 当前不可用，运行时回退 %s\t安装缺失命令或恢复默认 auto（omakase sys-backend --list locker 查看）\n' \
      "$configured" "$resolved"
  fi
  return 0
}

sys_locker_backend_command() { # [value]：结果写 REPLY（none 时为空，动作无需响应）
  local value="${1:-auto}" backend
  [ -n "$value" ] || value=auto
  LOCKER_ERROR=""
  if ! _locker_backend_known "$value"; then
    LOCKER_ERROR="未知的锁屏后端：$value（可选：auto ${LOCKER_BACKEND_CANDIDATES[*]}）"
    return 1
  fi
  if [ "$value" = none ]; then
    REPLY=""
    return 0
  fi
  if [ "$value" != auto ] && _locker_backend_available "$value"; then
    backend="$value"
  else
    _locker_backend_pick "$value"
    backend="$REPLY"
  fi
  case "$backend" in
    none) REPLY="" ;;
    custom) REPLY="${OMAKASE_LOCKER_CMD:-}" ;;
    *) REPLY="${LOCKER_PRESETS[$backend]}" ;;
  esac
}
