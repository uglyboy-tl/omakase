#!/usr/bin/env bash
# shellcheck disable=SC2034  # 结果变量由 api/brightness.sh 与 doctor/config.sh 读取
# sys/brightness.sh - 系统亮度后端：DDC/CI（ddcutil），内置屏回退 brightnessctl / xbacklight（没有 CLI）

import core/cache core/console config/engine sys/backend_utils

BRIGHTNESS_VCP=10 # MCCS 亮度代码
BRIGHTNESS_LOCK="${XDG_RUNTIME_DIR:-/tmp}/omakase-brightness-$UID.lock"
BRIGHTNESS_BACKEND_CANDIDATES=(ddcutil brightnessctl xbacklight)

# ddcutil 每次读硬件要 ~300ms 的 I2C 往返；连按时 30 秒内复用上次结果
BRIGHTNESS_CACHE_TTL=30

# 配置在真正调亮度时才读（模块级 fork 会拖慢每次 omakase 启动）
BRIGHTNESS_STEP=""
BRIGHTNESS_DDC_DISPLAY=""
BRIGHTNESS_BACKEND_CONFIG=""
_brightness_load_config() {
  [ -n "$BRIGHTNESS_STEP" ] && return 0
  omakase_conf_var BRIGHTNESS_STEP brightness_step 5
  omakase_conf_var BRIGHTNESS_DDC_DISPLAY ddc_display
  omakase_conf_var BRIGHTNESS_BACKEND_CONFIG brightness_backend auto
  case "$BRIGHTNESS_STEP" in '' | *[!0-9]*) BRIGHTNESS_STEP=5 ;; esac
}

# 不借 sudo：本项目不假设你有免密 sudo，也不该为了调亮度去要 root。
_brightness_ddc() {
  if [ -n "$BRIGHTNESS_DDC_DISPLAY" ]; then
    set -- "--display" "$BRIGHTNESS_DDC_DISPLAY" "$@"
  fi
  ddcutil "$@"
}

BRIGHTNESS_BACKEND=""
BRIGHTNESS_PERCENT=""
BRIGHTNESS_ERROR=""
_BRIGHTNESS_BACKEND_AUTO_DONE=0
_BRIGHTNESS_BACKEND_AUTO_OK=1
_BRIGHTNESS_BACKEND_AUTO_RESULT=""

_brightness_backend_available() { # <具体后端>
  command -v "${1:-}" > /dev/null 2>&1
}

# 读取当前亮度：结果写 REPLY；use_cache=1 时 ddcutil 走 TTL 缓存，doctor 用 0 绕过缓存
_brightness_backend_read() { # <backend> <use_cache>
  local backend="$1" use_cache="${2:-1}" out="" v=""
  REPLY=""
  case "$backend" in
    ddcutil)
      if [ "$use_cache" = 1 ] && cache.get brightness current "$BRIGHTNESS_CACHE_TTL" v && [ -n "$v" ]; then
        REPLY="$v"
        return 0
      fi
      out="$(_brightness_ddc getvcp "$BRIGHTNESS_VCP" --terse 2> /dev/null)" || return 1
      read -r _ _ _ v _ <<< "$out" || true
      case "$v" in '' | *[!0-9]*) v="" ;; esac
      [ -n "$v" ] || return 1
      REPLY="$v"
      [ "$use_cache" = 1 ] && cache.put brightness current "$v"
      return 0
      ;;
    brightnessctl)
      out="$(brightnessctl -m 2> /dev/null)" || return 1
      # 五列：device,class,current,percent%,max；取第 4 列并去掉 %
      IFS=, read -r _ _ _ v _ <<< "$out" || true
      v="${v%\%}"
      case "$v" in '' | *[!0-9]*) v="" ;; esac
      [ -n "$v" ] || return 1
      REPLY="$v"
      return 0
      ;;
    xbacklight)
      out="$(xbacklight -get 2> /dev/null || true)"
      [ -n "$out" ] || return 1
      v="${out%%.*}"
      case "$v" in '' | *[!0-9]*) v="" ;; esac
      [ -n "$v" ] || return 1
      REPLY="$v"
      return 0
      ;;
    *) return 1 ;;
  esac
}

_brightness_backend_usable() { # <backend>：0 可用 / 1 静态不可用 / 2 已装但读不出
  _brightness_backend_available "$1" || return 1
  _brightness_backend_read "$1" 1 || return 2
  BRIGHTNESS_PERCENT="$REPLY"
  [ -n "$BRIGHTNESS_PERCENT" ] || return 2
}

# 运行时自动选择：同一进程只执行一次；配置优先，失效时按候选顺序找实际可读的后端
_brightness_backend_auto() {
  local b configured configured_candidate="" first=1 any_available=0 rc
  if [ "$_BRIGHTNESS_BACKEND_AUTO_DONE" = 1 ]; then
    REPLY="$_BRIGHTNESS_BACKEND_AUTO_RESULT"
    return "$_BRIGHTNESS_BACKEND_AUTO_OK"
  fi
  _BRIGHTNESS_BACKEND_AUTO_DONE=1
  BRIGHTNESS_ERROR=""
  BRIGHTNESS_PERCENT=""
  _brightness_load_config
  configured="$BRIGHTNESS_BACKEND_CONFIG"
  if [ "$configured" != auto ] && sys_backend_is_known "$configured" "${BRIGHTNESS_BACKEND_CANDIDATES[@]}"; then
    configured_candidate="$configured"
  fi
  for b in ${configured_candidate:+"$configured_candidate"} "${BRIGHTNESS_BACKEND_CANDIDATES[@]}"; do
    if [ "$first" = 1 ]; then
      first=0
    elif [ "$b" = "$configured_candidate" ]; then
      continue
    fi
    rc=0
    _brightness_backend_usable "$b" || rc=$?
    if [ "$rc" = 0 ]; then
      REPLY="$b"
      _BRIGHTNESS_BACKEND_AUTO_RESULT="$REPLY"
      _BRIGHTNESS_BACKEND_AUTO_OK=0
      return 0
    fi
    [ "$rc" = 2 ] && any_available=1
  done
  if [ "$any_available" = 0 ]; then
    BRIGHTNESS_ERROR="亮度后端都没法用：缺 ddcutil/brightnessctl/xbacklight"
  else
    BRIGHTNESS_ERROR="亮度后端都没法用：已安装的后端都不可用"
  fi
  _BRIGHTNESS_BACKEND_AUTO_RESULT=""
  _BRIGHTNESS_BACKEND_AUTO_OK=1
  return 1
}

sys_brightness_backend_available() {
  BRIGHTNESS_BACKEND=""
  _brightness_backend_auto || return 1
  BRIGHTNESS_BACKEND="$REPLY"
}

sys_brightness_backend_choices() {
  sys_backend_choices_emit _brightness_backend_available "${BRIGHTNESS_BACKEND_CANDIDATES[@]}"
}

sys_brightness_backend_resolve() { # <value>：结果写 REPLY
  local value="${1:-auto}"
  sys_backend_resolve_checked brightness_backend _brightness_backend_available "$value" "${BRIGHTNESS_BACKEND_CANDIDATES[@]}" || return 1
  REPLY="$_SYS_BACKEND_RESOLVED"
}

_brightness_backend_doctor() { # <backend>：单个后端深度探活，绕过缓存，输出 check 行
  local backend="$1" fix="检查显示器权限、ddc_display 或驱动"
  _brightness_load_config
  if _brightness_backend_read "$backend" 0; then
    printf 'check\tok\t亮度后端 %s 可读：%s%%\t\n' "$backend" "${REPLY:-?}"
    return 0
  fi
  if [ "$backend" = ddcutil ] && command -v ddcutil > /dev/null 2>&1 &&
    ! id -nG 2> /dev/null | grep -qw i2c; then
    fix="外接屏调光需要 i2c 组权限：sudo usermod -aG i2c ${USER:-$(id -un)}（重新登录生效）"
  fi
  printf 'check\tnote\t亮度后端 %s 读不出当前亮度\t%s\n' "$backend" "$fix"
}

sys_brightness_backend_doctor() {
  local b
  while IFS= read -r b; do
    [ -n "$b" ] || continue
    _brightness_backend_doctor "$b"
  done < <(sys_brightness_backend_choices)
  sys_backend_config_doctor brightness_backend brightness _brightness_backend_available "${BRIGHTNESS_BACKEND_CANDIDATES[@]}"
}

_brightness_backend_set() { # <backend> <sign> <step>
  local backend="$1" sign="$2" step="$3"
  _brightness_load_config
  case "$backend" in
    ddcutil)
      # DDC/I2C 单次往返 ~300ms，丢后台串行执行；flock 防止连按并发访问
      # 不加 --noverify：ddcutil 2.x 默认自带了 verify，再传它就报
      # "Both --verify and --noverify specified" 并拒绝执行
      (
        flock -x 9
        _brightness_ddc setvcp "$BRIGHTNESS_VCP" "$sign" "$step" > /dev/null 2>&1 ||
          {
            cache.clear brightness
            console.stderr "亮度下发失败：显示器拒绝或 ddcutil 报错"
          }
      ) 9> "$BRIGHTNESS_LOCK" > /dev/null &
      ;;
    brightnessctl)
      brightnessctl -q set "${step}%${sign}" > /dev/null 2>&1 || {
        BRIGHTNESS_ERROR="亮度后端 brightnessctl 亮度下发失败"
        return 1
      }
      ;;
    xbacklight)
      xbacklight "${sign}${step}" > /dev/null 2>&1 || {
        BRIGHTNESS_ERROR="亮度后端 xbacklight 亮度下发失败"
        return 1
      }
      ;;
  esac
}

sys_brightness_backend_get() {
  sys_brightness_backend_available || return 1
  [ -n "$BRIGHTNESS_PERCENT" ] || {
    BRIGHTNESS_ERROR="亮度后端 $BRIGHTNESS_BACKEND 读不出当前亮度"
    return 1
  }
}

sys_brightness_backend_step() { # <up|down> <step>
  local dir="$1" step="$2" backend cur new sign
  sys_brightness_backend_get || return 1
  backend="$BRIGHTNESS_BACKEND"
  cur="${BRIGHTNESS_PERCENT:-50}"
  if [ "$dir" = up ]; then
    new=$((cur + step))
    [ "$new" -gt 100 ] && new=100
    sign=+
  else
    new=$((cur - step))
    [ "$new" -lt 0 ] && new=0
    sign=-
  fi
  # ddcutil 的当前值走缓存，先写再异步下发（连按时取到的是最新值）
  [ "$backend" = ddcutil ] && cache.put brightness current "$new"
  BRIGHTNESS_PERCENT="$new"
  if [ "$new" -ne "$cur" ]; then
    _brightness_backend_set "$backend" "$sign" "$step" || return 1
  fi
}
