#!/usr/bin/env bash
# api/brightness/api.sh - 亮度：外接屏走 ddcutil（DDC/CI），内置屏回退 brightnessctl / xbacklight

import core/args config api/notify plugin/alias

BRIGHTNESS_VCP=10 # MCCS 亮度代码
BRIGHTNESS_ICON="󰃠"
BRIGHTNESS_STATE="${XDG_STATE_HOME:-$HOME/.local/state}/omakase/brightness/current"
BRIGHTNESS_LOCK="${XDG_RUNTIME_DIR:-/tmp}/omakase-brightness-$UID.lock"

# 配置在真正调亮度时才读（模块级 fork 会拖慢每次 omakase 启动）
BRIGHTNESS_STEP=""
BRIGHTNESS_CACHE_TTL=""
BRIGHTNESS_DDC_DISPLAY=""
_brightness_load_config() {
  [ -n "$BRIGHTNESS_STEP" ] && return 0
  BRIGHTNESS_STEP="$(omakase_conf brightness_step 5)"
  BRIGHTNESS_CACHE_TTL="$(omakase_conf brightness_cache_seconds 30)"
  BRIGHTNESS_DDC_DISPLAY="$(omakase_conf ddc_display)"
  case "$BRIGHTNESS_STEP" in '' | *[!0-9]*) BRIGHTNESS_STEP=5 ;; esac
  case "$BRIGHTNESS_CACHE_TTL" in '' | *[!0-9]*) BRIGHTNESS_CACHE_TTL=30 ;; esac
}

# 不借 sudo：本项目不假设你有免密 sudo，也不该为了调亮度去要 root。
_brightness_ddc() {
  if [ -n "$BRIGHTNESS_DDC_DISPLAY" ]; then
    set -- "--display" "$BRIGHTNESS_DDC_DISPLAY" "$@"
  fi
  ddcutil "$@"
}

_BRIGHTNESS_HINTED=0
_brightness_ddc_hint() {
  [ "$_BRIGHTNESS_HINTED" = 0 ] || return 0
  command -v ddcutil > /dev/null 2>&1 || return 0
  id -nG 2> /dev/null | grep -qw i2c && return 0
  _BRIGHTNESS_HINTED=1
  printf '外接屏调光需要 i2c 组权限：sudo usermod -aG i2c %s（重新登录生效）\n' \
    "${USER:-$(id -un)}" >&2
}

# 状态文件格式：<百分比> <epoch>
_brightness_state() { [ -f "$BRIGHTNESS_STATE" ] && cat "$BRIGHTNESS_STATE" 2> /dev/null || true; }

_brightness_save_state() {
  mkdir -p "$(dirname "$BRIGHTNESS_STATE")"
  printf '%s %s' "$1" "$(date +%s)" > "$BRIGHTNESS_STATE"
}

_brightness_state_value() { printf '%s' "${1%% *}"; }

_brightness_state_fresh() {
  local raw="${1:-}" ts now
  ts="${raw##* }"
  case "$ts" in '' | *[!0-9]*) return 1 ;; esac
  now="$(date +%s)"
  [ $((now - ts)) -lt "$BRIGHTNESS_CACHE_TTL" ]
}

# 探测就是「能不能跑出数」：命令不在时探针自己会失败，不需要先 command -v
brightness_detect_backend() {
  _brightness_load_config
  # 缓存新鲜 = 最近一次 ddcutil 读取成功，省掉这次 ~300ms 的探测
  if _brightness_state_fresh "$(_brightness_state)"; then
    printf 'ddcutil'
    return 0
  fi
  if _brightness_ddc getvcp "$BRIGHTNESS_VCP" --terse > /dev/null 2>&1; then
    printf 'ddcutil'
    return 0
  fi
  # 探测失败时只有明确配了 ddc_display 才提示补权限，否则静默用内置屏
  if [ -n "$BRIGHTNESS_DDC_DISPLAY" ]; then _brightness_ddc_hint; fi
  if brightnessctl -m > /dev/null 2>&1; then
    printf 'brightnessctl'
    return 0
  fi
  if [ -n "$(xbacklight -get 2> /dev/null)" ]; then
    printf 'xbacklight'
    return 0
  fi
  return 1
}

brightness_percent() {
  local v
  _brightness_load_config # 探测在子 shell 里跑，这里的配置要自己保证已读
  case "$1" in
    ddcutil)
      # 缓存只在短时间内有效（连按时省掉 I2C 往返），过期就重读硬件
      local raw
      raw="$(_brightness_state)"
      if _brightness_state_fresh "$raw"; then
        _brightness_state_value "$raw"
        return 0
      fi
      v="$(_brightness_ddc getvcp "$BRIGHTNESS_VCP" --terse 2> /dev/null | awk '{print $4}')"
      case "$v" in '' | *[!0-9]*) return 1 ;; esac
      _brightness_save_state "$v"
      printf '%s' "$v"
      ;;
    brightnessctl) brightnessctl -m 2> /dev/null | cut -d, -f4 | tr -d '%' ;;
    xbacklight) xbacklight -get 2> /dev/null | cut -d. -f1 ;;
  esac
}

brightness_step() { # <backend> <+|->
  local backend="$1" sign="$2"
  _brightness_load_config
  case "$backend" in
    ddcutil)
      # DDC/I2C 单次往返 ~300ms，丢后台串行执行；flock 防止连按并发访问
      # 不加 --noverify：ddcutil 2.x 默认自带了 verify，再传它就报
      # "Both --verify and --noverify specified" 并拒绝执行
      (
        flock -x 9
        _brightness_ddc setvcp "$BRIGHTNESS_VCP" "$sign" "$BRIGHTNESS_STEP" ||
          {
            rm -f "$BRIGHTNESS_STATE"
            notify_error "亮度下发失败：显示器拒绝或 ddcutil 报错"
          }
      ) 9> "$BRIGHTNESS_LOCK" > /dev/null 2>&1 &
      ;;
    brightnessctl) brightnessctl -q set "${BRIGHTNESS_STEP}%${sign}" > /dev/null 2>&1 || true ;;
    xbacklight) xbacklight "${sign}${BRIGHTNESS_STEP}" > /dev/null 2>&1 || true ;;
  esac
}

brightness_run() {
  local dir="$1" backend cur new sign
  _brightness_load_config
  backend="$(brightness_detect_backend)" || {
    _brightness_ddc_hint
    printf '亮度后端都没法用（ddcutil / brightnessctl / xbacklight 已装但读不出数值）\n' >&2
    notify_error "亮度调节不可用：后端读不出当前值"
    return 0 # 键位触发的场景不该让上层报错
  }

  cur="$(brightness_percent "$backend")"
  cur="${cur:-50}"
  if [ "$dir" = up ]; then
    new=$((cur + BRIGHTNESS_STEP))
    [ "$new" -gt 100 ] && new=100
    sign=+
  else
    new=$((cur - BRIGHTNESS_STEP))
    [ "$new" -lt 0 ] && new=0
    sign=-
  fi
  # ddcutil 的当前值缓存在状态文件里，先写再异步下发（连按时取到的是最新值）
  [ "$backend" = ddcutil ] && _brightness_save_state "$new"
  notify_osd "$new" "$BRIGHTNESS_ICON  ${new}%"
  [ "$new" -ne "$cur" ] && brightness_step "$backend" "$sign" || true
}

brightness_cli() {
  plugin_alias_exec brightness "$@" && return 0
  args.init "亮度：up | down | get"
  args.add_options "ARG" "动作" "up | down | get"
  args.process "$@"
  # shellcheck disable=SC2155 # nameref 拆两句会变成给目标赋值
  declare -n pos=$(args.args)
  case "${pos[0]:-}" in
    up | down) brightness_run "${pos[0]}" ;;
    get)
      local backend
      _brightness_load_config
      backend="$(brightness_detect_backend)" || return 1
      printf '%s' "$(brightness_percent "$backend")"
      ;;
    '')
      args.show_help >&2
      return 1
      ;;
    *)
      printf '未知动作：%s（up | down | get）\n' "${pos[0]}" >&2
      return 1
      ;;
  esac
}
