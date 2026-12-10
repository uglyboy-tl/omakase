#!/usr/bin/env bash
# polybar-float - 开关 Polybar 悬浮效果（阴影 + 毛玻璃）：设/删窗口属性 `_POLYBAR_FLOAT`
# 子命令: requires | label | apply <0|1> [settle]
#
# 状态记在「开」上：属性存在 = 悬浮开，属性不存在 = 关（无阴影 + 不模糊）。
# 这样 polybar 重载重建窗口、属性丢失时只会回落到默认的关，不会先闪一下阴影。
set -euo pipefail

source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../lib/core/import.sh"
import picom

PROP=_POLYBAR_FLOAT

set_float() {
  local state="$1" settle="${2:-}" wid tries=1 i
  # 等 polybar 窗口：登录时 session 早于 bar 起来，这里自己等（最多 10 秒）
  if [ "$state" = "1" ]; then
    for ((i = 0; i < 50; i++)); do
      xdotool search --class -- Polybar > /dev/null 2>&1 && break
      sleep 0.2
    done
  fi
  # state=0 时不需要轮询：属性删除后即便新窗口出现，默认状态本来就是关
  [ "$state" = "1" ] && [ -n "$settle" ] && tries=20
  for _ in $(seq 1 "$tries"); do
    for wid in $(xdotool search --class -- Polybar 2> /dev/null || true); do
      if [ "$state" = "1" ]; then
        xprop -id "$wid" -f "$PROP" 32c -set "$PROP" 1 > /dev/null 2>&1 || true
      else
        xprop -id "$wid" -remove "$PROP" > /dev/null 2>&1 || true
      fi
    done
    [ -z "$settle" ] && break
    sleep 0.2
  done
  # 属性落定后再让 picom 重算，否则新状态要等下一次窗口重绘才生效
  picom_reload
}

case "${1:-}" in
  requires) printf '%s\n' "picom polybar xdotool xprop" ;;
  label) printf '%s\n' "Polybar 悬浮效果" ;;
  default) printf '%s\n' 0 ;;
  apply) set_float "${2:-1}" "${3:-}" ;;
esac
