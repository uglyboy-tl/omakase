#!/usr/bin/env bash
# shellcheck disable=SC2034  # 结果变量由 api/brightness.sh 读取
# sys/brightness.sh - 系统亮度后端：DDC/CI（ddcutil），内置屏回退 brightnessctl / xbacklight（没有 CLI）

import core/cache config/engine sys/notify sys/protocol

BRIGHTNESS_VCP=10 # MCCS 亮度代码
BRIGHTNESS_LOCK="${XDG_RUNTIME_DIR:-/tmp}/omakase-brightness-$UID.lock"
BRIGHTNESS_BACKEND_CANDIDATES=(ddcutil brightnessctl xbacklight)

# ddcutil 每次读硬件要 ~300ms 的 I2C 往返；连按时 30 秒内复用上次结果
BRIGHTNESS_CACHE_TTL=30

# 配置在真正调亮度时才读（模块级 fork 会拖慢每次 omakase 启动）
BRIGHTNESS_STEP=""
BRIGHTNESS_DDC_DISPLAY=""
BRIGHTNESS_BACKEND_CONFIG=""
brightness_load_config() {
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

_BRIGHTNESS_HINTED=0
brightness_ddc_hint() {
  [ "$_BRIGHTNESS_HINTED" = 0 ] || return 0
  command -v ddcutil > /dev/null 2>&1 || return 0
  id -nG 2> /dev/null | grep -qw i2c && return 0
  _BRIGHTNESS_HINTED=1
  printf '外接屏调光需要 i2c 组权限：sudo usermod -aG i2c %s（重新登录生效）\n' \
    "${USER:-$(id -un)}" >&2
}

# 探测并读当前亮度：结果写 BRIGHTNESS_BACKEND / BRIGHTNESS_PERCENT（不 echo，调用方无需子 shell）
# 探测和取初值在同一次读取里完成；ddcutil 读值走通用 TTL 缓存，避免重复 I2C 探测
BRIGHTNESS_BACKEND=""
BRIGHTNESS_PERCENT=""
_sys_brightness_backend_available() { # <具体后端>
  command -v "${1:-}" > /dev/null 2>&1
}

brightness_read() {
  brightness_load_config
  BRIGHTNESS_BACKEND=""
  BRIGHTNESS_PERCENT=""
  REQUIRES_COMMANDS=()
  REQUIRES_MISSING=""
  local out="" v="" b configured="${BRIGHTNESS_BACKEND_CONFIG:-auto}"
  local -a try=()
  if ! sys_backend_is_known "$configured" "${BRIGHTNESS_BACKEND_CANDIDATES[@]}"; then
    REQUIRES_MISSING="$configured（未知后端）"
    return 1
  fi
  # 显式配置且命令存在时只试它；命令缺失或 auto 才按候选顺序尝试
  if [ "$configured" != auto ] && _sys_brightness_backend_available "$configured"; then
    try+=("$configured")
    REQUIRES_COMMANDS+=("$configured")
  else
    for b in "${BRIGHTNESS_BACKEND_CANDIDATES[@]}"; do
      _sys_brightness_backend_available "$b" || continue
      try+=("$b")
      REQUIRES_COMMANDS+=("$b")
    done
  fi
  if [ "${#try[@]}" -eq 0 ]; then
    if [ "$configured" = auto ]; then
      REQUIRES_MISSING="ddcutil/brightnessctl/xbacklight"
    else
      REQUIRES_MISSING="$configured 不可用，且无可回退后端"
    fi
    return 1
  fi

  for b in "${try[@]}"; do
    case "$b" in
      ddcutil)
        if cache.get brightness current "$BRIGHTNESS_CACHE_TTL" v && [ -n "$v" ]; then
          BRIGHTNESS_BACKEND=ddcutil
          BRIGHTNESS_PERCENT="$v"
          return 0
        fi
        if out="$(_brightness_ddc getvcp "$BRIGHTNESS_VCP" --terse 2> /dev/null)"; then
          # 沿用旧探测语义：能跑出 0 = ddcutil 后端；输出可解析时顺手复用值并写缓存
          read -r _ _ _ v _ <<< "$out" || true
          case "$v" in '' | *[!0-9]*) v="" ;; esac
          BRIGHTNESS_BACKEND=ddcutil
          if [ -n "$v" ]; then
            cache.put brightness current "$v"
            BRIGHTNESS_PERCENT="$v"
          fi
          return 0
        fi
        # 探测失败时只有明确配了 ddc_display 才提示补权限，否则静默回退
        if [ -n "$BRIGHTNESS_DDC_DISPLAY" ]; then brightness_ddc_hint; fi
        ;;
      brightnessctl)
        if out="$(brightnessctl -m 2> /dev/null)"; then
          # 五列：device,class,current,percent%,max；取第 4 列并去掉 %
          v=""
          IFS=, read -r _ _ _ v _ <<< "$out" || true
          v="${v%\%}"
          case "$v" in '' | *[!0-9]*) v="" ;; esac
          BRIGHTNESS_BACKEND=brightnessctl
          BRIGHTNESS_PERCENT="$v"
          return 0
        fi
        ;;
      xbacklight)
        out="$(xbacklight -get 2> /dev/null || true)"
        if [ -n "$out" ]; then
          v="${out%%.*}"
          case "$v" in '' | *[!0-9]*) v="" ;; esac
          BRIGHTNESS_BACKEND=xbacklight
          BRIGHTNESS_PERCENT="$v"
          return 0
        fi
        ;;
    esac
  done
  return 1
}

brightness_step() { # <backend> <+|->
  local backend="$1" sign="$2"
  brightness_load_config
  case "$backend" in
    ddcutil)
      # DDC/I2C 单次往返 ~300ms，丢后台串行执行；flock 防止连按并发访问
      # 不加 --noverify：ddcutil 2.x 默认自带了 verify，再传它就报
      # "Both --verify and --noverify specified" 并拒绝执行
      (
        flock -x 9
        _brightness_ddc setvcp "$BRIGHTNESS_VCP" "$sign" "$BRIGHTNESS_STEP" ||
          {
            cache.clear brightness
            sys_notify_send -u critical 设置 "亮度下发失败：显示器拒绝或 ddcutil 报错" || true
          }
      ) 9> "$BRIGHTNESS_LOCK" > /dev/null 2>&1 &
      ;;
    brightnessctl) brightnessctl -q set "${BRIGHTNESS_STEP}%${sign}" > /dev/null 2>&1 || true ;;
    xbacklight) xbacklight "${sign}${BRIGHTNESS_STEP}" > /dev/null 2>&1 || true ;;
  esac
}

sys_brightness_backend() { # resolve [--choices] [value] | doctor
  case "${1:-}" in
    resolve)
      if [ "${2:-}" = --choices ]; then
        sys_backend_choices_emit _sys_brightness_backend_available "${BRIGHTNESS_BACKEND_CANDIDATES[@]}"
        return 0
      fi
      sys_backend_resolve_checked brightness_backend _sys_brightness_backend_available "${2:-auto}" "${BRIGHTNESS_BACKEND_CANDIDATES[@]}" || return 1
      printf '%s\n' "$_SYS_BACKEND_RESOLVED"
      ;;
    doctor)
      printf 'dep\tsys/brightness\tbad\tcmd:ddcutil|brightnessctl|xbacklight\t亮度后端\n'
      sys_backend_doctor_check brightness_backend _sys_brightness_backend_available "${BRIGHTNESS_BACKEND_CANDIDATES[@]}"
      ;;
    *)
      printf 'sys/brightness: 未知协议动作：%s\n' "${1:-}" >&2
      return 1
      ;;
  esac
}
