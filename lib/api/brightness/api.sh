#!/usr/bin/env bash
# api/brightness/api.sh - 亮度：外接屏走 ddcutil（DDC/CI），内置屏回退 brightnessctl / xbacklight

import core/args core/cache config api/notify plugin/alias requires

BRIGHTNESS_VCP=10 # MCCS 亮度代码
BRIGHTNESS_ICON="󰃠"
BRIGHTNESS_LOCK="${XDG_RUNTIME_DIR:-/tmp}/omakase-brightness-$UID.lock"

# ddcutil 每次读硬件要 ~300ms 的 I2C 往返；连按时 30 秒内复用上次结果
BRIGHTNESS_CACHE_TTL=30

# 配置在真正调亮度时才读（模块级 fork 会拖慢每次 omakase 启动）
BRIGHTNESS_STEP=""
BRIGHTNESS_DDC_DISPLAY=""
_brightness_load_config() {
  [ -n "$BRIGHTNESS_STEP" ] && return 0
  omakase_conf_var BRIGHTNESS_STEP brightness_step 5
  omakase_conf_var BRIGHTNESS_DDC_DISPLAY ddc_display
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
_brightness_ddc_hint() {
  [ "$_BRIGHTNESS_HINTED" = 0 ] || return 0
  command -v ddcutil > /dev/null 2>&1 || return 0
  id -nG 2> /dev/null | grep -qw i2c && return 0
  _BRIGHTNESS_HINTED=1
  printf '外接屏调光需要 i2c 组权限：sudo usermod -aG i2c %s（重新登录生效）\n' \
    "${USER:-$(id -un)}" >&2
}

# 探测并读当前亮度：结果写 _BRIGHTNESS_BACKEND / _BRIGHTNESS_PERCENT（不 echo，调用方无需子 shell）
# 探测和取初值在同一次读取里完成；ddcutil 读值走通用 TTL 缓存，避免重复 I2C 探测
_BRIGHTNESS_BACKEND=""
_BRIGHTNESS_PERCENT=""
brightness_read() {
  requires_check_self || return 1
  _brightness_load_config
  _BRIGHTNESS_BACKEND=""
  _BRIGHTNESS_PERCENT=""
  local out="" v=""
  if cache.get brightness current "$BRIGHTNESS_CACHE_TTL" v && [ -n "$v" ]; then
    _BRIGHTNESS_BACKEND=ddcutil
    _BRIGHTNESS_PERCENT="$v"
    return 0
  fi

  local b
  for b in "${REQUIRES_COMMANDS[@]}"; do
    case "$b" in
      ddcutil)
        if out="$(_brightness_ddc getvcp "$BRIGHTNESS_VCP" --terse 2> /dev/null)"; then
          # 沿用旧探测语义：能跑出 0 = ddcutil 后端；输出可解析时顺手复用值并写缓存
          read -r _ _ _ v _ <<< "$out" || true
          case "$v" in '' | *[!0-9]*) v="" ;; esac
          _BRIGHTNESS_BACKEND=ddcutil
          if [ -n "$v" ]; then
            cache.put brightness current "$v"
            _BRIGHTNESS_PERCENT="$v"
          fi
          return 0
        fi
        # 探测失败时只有明确配了 ddc_display 才提示补权限，否则静默用内置屏
        if [ -n "$BRIGHTNESS_DDC_DISPLAY" ]; then _brightness_ddc_hint; fi
        ;;
      brightnessctl)
        if out="$(brightnessctl -m 2> /dev/null)"; then
          # 五列：device,class,current,percent%,max；取第 4 列并去掉 %
          v=""
          IFS=, read -r _ _ _ v _ <<< "$out" || true
          v="${v%\%}"
          case "$v" in '' | *[!0-9]*) v="" ;; esac
          _BRIGHTNESS_BACKEND=brightnessctl
          _BRIGHTNESS_PERCENT="$v"
          return 0
        fi
        ;;
      xbacklight)
        out="$(xbacklight -get 2> /dev/null || true)"
        if [ -n "$out" ]; then
          v="${out%%.*}"
          case "$v" in '' | *[!0-9]*) v="" ;; esac
          _BRIGHTNESS_BACKEND=xbacklight
          _BRIGHTNESS_PERCENT="$v"
          return 0
        fi
        ;;
    esac
  done
  return 1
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
            cache.clear brightness
            notify_error "亮度下发失败：显示器拒绝或 ddcutil 报错"
          }
      ) 9> "$BRIGHTNESS_LOCK" > /dev/null 2>&1 &
      ;;
    brightnessctl) brightnessctl -q set "${BRIGHTNESS_STEP}%${sign}" > /dev/null 2>&1 || true ;;
    xbacklight) xbacklight "${sign}${BRIGHTNESS_STEP}" > /dev/null 2>&1 || true ;;
  esac
}

_brightness_unavailable_msg() {
  if [ -n "${REQUIRES_MISSING:-}" ]; then
    printf '亮度后端都没法用：缺 %s\n' "$REQUIRES_MISSING" >&2
  elif [ -n "${REQUIRES_COMMANDS[*]:-}" ]; then
    printf '亮度后端都没法用（%s 已装但读不出数值）\n' "${REQUIRES_COMMANDS[*]}" >&2
  else
    printf '亮度后端都没法用（requires 没有可用后端）\n' >&2
  fi
}

brightness_run() {
  local dir="$1" backend cur new sign
  _brightness_load_config
  brightness_read || {
    _brightness_ddc_hint
    _brightness_unavailable_msg
    notify_error "亮度调节不可用：后端读不出当前值"
    return 0 # 键位触发的场景不该让上层报错
  }
  backend="$_BRIGHTNESS_BACKEND"
  cur="${_BRIGHTNESS_PERCENT:-50}"
  if [ "$dir" = up ]; then
    new=$((cur + BRIGHTNESS_STEP))
    [ "$new" -gt 100 ] && new=100
    sign=+
  else
    new=$((cur - BRIGHTNESS_STEP))
    [ "$new" -lt 0 ] && new=0
    sign=-
  fi
  # ddcutil 的当前值走缓存，先写再异步下发（连按时取到的是最新值）
  [ "$backend" = ddcutil ] && cache.put brightness current "$new"
  notify_osd "$new" "$BRIGHTNESS_ICON  ${new}%"
  [ "$new" -ne "$cur" ] && brightness_step "$backend" "$sign" || true
}

brightness_cli() {
  plugin_alias_exec brightness "$@" && return 0
  args.init "亮度：up | down | get"
  args.add_options "ARG" "动作" "up | down | get"
  args.process "$@"
  local _args_name
  args.args _args_name
  declare -n pos="$_args_name"
  case "${pos[0]:-}" in
    up | down) brightness_run "${pos[0]}" ;;
    get)
      brightness_read || {
        _brightness_unavailable_msg
        return 1
      }
      printf '%s' "$_BRIGHTNESS_PERCENT"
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
