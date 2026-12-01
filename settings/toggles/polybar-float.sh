#!/usr/bin/env bash
# polybar-float - 开关 Polybar 悬浮效果（阴影 + 毛玻璃）：设/删窗口属性 `_POLYBAR_FLOAT`
# 子命令: requires | label | apply <0|1> [settle]
#
# 状态记在「开」上：属性存在 = 悬浮开，属性不存在 = 关（无阴影 + 不模糊）。
# 这样 polybar 重载重建窗口、属性丢失时只会回落到默认的关，不会先闪一下阴影。
# picom 只在窗口重映射或 reinit 时重算，故套用后调 picom_reload（稳定性判断在 lib 里）。
set -euo pipefail

# 自定位仓库根（settings/toggles/x.sh -> 仓库根），不依赖安装路径
: "${OMAKASE_HOME:=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../.." && pwd)}"
export OMAKASE_HOME

source "$OMAKASE_HOME/lib/picom.sh"

PROP=_POLYBAR_FLOAT

set_float() {
  local state="$1" settle="${2:-}" wid tries=1
  # state=0 时不需要轮询：属性删除后即便新窗口出现，默认状态本来就是关
  [ "$state" = "1" ] && [ -n "$settle" ] && tries=20
  for _ in $(seq 1 "$tries"); do
    for wid in $(xdotool search --class -- Polybar 2>/dev/null || true); do
      if [ "$state" = "1" ]; then
        xprop -id "$wid" -f "$PROP" 32c -set "$PROP" 1 >/dev/null 2>&1 || true
      else
        xprop -id "$wid" -remove "$PROP" >/dev/null 2>&1 || true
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
  default) printf '%s\n' 0 ;;   # 默认：无阴影 + 不模糊（透明）
  apply) set_float "${2:-1}" "${3:-}" ;;
esac
