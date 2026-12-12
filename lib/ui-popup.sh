#!/usr/bin/env bash
# ui-popup.sh - 弹窗定位：让 rofi 跟着 polybar 的实际位置走
#
# 位置全部从别处现读，不写死：
#   纵向：bar 的几何（顶部就贴下面、底部就贴上面）
#   横向：点击点居中 —— polybar 不对外暴露模块坐标（click-left 与 %{A1:} 都只给按钮号），
#         点击瞬间指针必然落在被点的模块内，这是唯一不用猜模块宽度的横向信息源。
#   边距：取 bspwm 的 window_gap —— 页面边距用整值（跟 bspwm 的窗口一致），
#         弹窗与 bar 之间用一半（比 bspwm 的缝隙小，让人看出它是从 bar 上长出来的）。
# 太靠边时夹取到显示器内，永不抛出屏幕；键盘唤起的命令指针不在 bar 上，
# 退到 --side 声明的 bar 端部作为中心点。
#
# 输出是 rofi 的 -theme-str 片段；--argv 时逐行输出（含 -monitor），
# 调用方用 mapfile -t 接走即可。无图形会话或取不到几何时什么也不输出、返回 0，
# rofi 落到主题里的默认位置，不会因为定位失败而不弹。

import core/args core/console

# popup_compute 的输入输出都是全局量：坐标用根窗口绝对坐标，输出是显示器相对坐标。
# MARGIN / GAP 的初始值是 bspwm 读不到时的兜底（cli 里会用 bspc 的值覆盖）。
declare -g POPUP_W=0 POPUP_SIDE=right POPUP_MARGIN=10 POPUP_GAP=5
declare -g POPUP_BAR_X=0 POPUP_BAR_Y=0 POPUP_BAR_W=0 POPUP_BAR_H=0
declare -g POPUP_DISPLAY_NAME="" POPUP_DISPLAY_X=0 POPUP_DISPLAY_Y=0 \
  POPUP_DISPLAY_W=0 POPUP_DISPLAY_H=0
declare -g POPUP_PTR_X="" POPUP_PTR_Y=""
declare -g POPUP_LOC="north west" POPUP_OX=0 POPUP_OY=0

popup_compute() {
  local bar_bottom=$((POPUP_BAR_Y + POPUP_BAR_H)) anchor_x x x_min x_max
  POPUP_LOC="north west"
  POPUP_OY=$((POPUP_BAR_Y + POPUP_BAR_H + POPUP_GAP - POPUP_DISPLAY_Y))
  # bar 中心落在显示器下半 -> 弹窗改从下往上贴，同时换成 south 锚点
  if [ $((POPUP_BAR_Y + POPUP_BAR_H / 2)) -ge $((POPUP_DISPLAY_Y + POPUP_DISPLAY_H / 2)) ]; then
    POPUP_LOC="south west"
    POPUP_OY=$((POPUP_BAR_Y - POPUP_GAP - POPUP_DISPLAY_Y - POPUP_DISPLAY_H))
  fi

  if [ -n "$POPUP_PTR_Y" ] &&
    [ "$POPUP_PTR_Y" -ge "$POPUP_BAR_Y" ] && [ "$POPUP_PTR_Y" -lt "$bar_bottom" ]; then
    anchor_x="$POPUP_PTR_X"
  else
    if [ "$POPUP_SIDE" = left ]; then
      anchor_x="$POPUP_BAR_X"
    else
      anchor_x=$((POPUP_BAR_X + POPUP_BAR_W))
    fi
  fi

  x=$((anchor_x - POPUP_W / 2))

  # 夹取时留页边距（与 bspwm 的 window_gap 一致）；
  # 弹窗比可用宽度还宽时以左边为界，宁可溢出右边也不出左边
  x_min=$((POPUP_DISPLAY_X + POPUP_MARGIN))
  x_max=$((POPUP_DISPLAY_X + POPUP_DISPLAY_W - POPUP_W - POPUP_MARGIN))
  if [ "$x_max" -lt "$x_min" ]; then x_max="$x_min"; fi
  if [ "$x" -lt "$x_min" ]; then x="$x_min"; fi
  if [ "$x" -gt "$x_max" ]; then x="$x_max"; fi

  POPUP_OX=$((x - POPUP_DISPLAY_X))
}

# bspwm 的 window_gap：页边距与跟 bar 的间距都从它派生，不在本文件写死
_popup_bspwm_gap() {
  [ -n "${DISPLAY:-}" ] || return 1
  command -v bspc > /dev/null 2>&1 || return 1
  local gap
  gap="$(bspc config window_gap 2> /dev/null)" || return 1
  case "$gap" in '' | *[!0-9]*) return 1 ;; esac
  printf '%s' "$gap"
}

# 从 xdotool 的 --shell 输出里取一个键（输出是多行 KEY=VALUE）
_popup_field() { # <键> <shell 格式输出>
  local line
  while IFS= read -r line; do
    case "$line" in
      "$1="*)
        printf '%s' "${line#*=}"; return 0
        ;;
    esac
  done <<< "$2"
  return 1
}

_popup_pointer() {
  POPUP_PTR_X="" POPUP_PTR_Y=""
  [ -n "${DISPLAY:-}" ] || return 0
  command -v xdotool > /dev/null 2>&1 || return 0
  local out x y
  out="$(xdotool getmouselocation --shell 2> /dev/null)" || return 0
  x="$(_popup_field X "$out")" || return 0
  y="$(_popup_field Y "$out")" || return 0
  case "$x$y" in '' | *[!0-9]*) return 0 ;; esac
  POPUP_PTR_X="$x"
  POPUP_PTR_Y="$y"
}

# 选一条 bar：指针所在的那条优先，否则第一条（多屏时指针位置就是屏幕归属）
_popup_bar() {
  POPUP_BAR_X=0 POPUP_BAR_Y=0 POPUP_BAR_W=0 POPUP_BAR_H=0
  [ -n "${DISPLAY:-}" ] || return 1
  command -v xdotool > /dev/null 2>&1 || return 1
  local wid out gx gy gw gh found=""
  while IFS= read -r wid; do
    [ -n "$wid" ] || continue
    out="$(xdotool getwindowgeometry --shell "$wid" 2> /dev/null)" || continue
    gx="$(_popup_field X "$out")" || continue
    gy="$(_popup_field Y "$out")" || continue
    gw="$(_popup_field WIDTH "$out")" || continue
    gh="$(_popup_field HEIGHT "$out")" || continue
    [ -n "$found" ] || found="$gx $gy $gw $gh"
    if [ -n "$POPUP_PTR_Y" ] &&
      [ "$POPUP_PTR_X" -ge "$gx" ] && [ "$POPUP_PTR_X" -lt $((gx + gw)) ] &&
      [ "$POPUP_PTR_Y" -ge "$gy" ] && [ "$POPUP_PTR_Y" -lt $((gy + gh)) ]; then
      found="$gx $gy $gw $gh"
      break
    fi
  done < <(xdotool search --class -- Polybar 2> /dev/null || true)
  [ -n "$found" ] || return 1
  read -r POPUP_BAR_X POPUP_BAR_Y POPUP_BAR_W POPUP_BAR_H <<< "$found"
}

# 参考点（bar 中心，没 bar 就用指针）落在哪个显示器上
_popup_display_for() { # <x> <y>
  POPUP_DISPLAY_NAME="" POPUP_DISPLAY_X=0 POPUP_DISPLAY_Y=0 POPUP_DISPLAY_W=0 POPUP_DISPLAY_H=0
  local rx="$1" ry="$2" name x y w h first="" first_name=""
  while read -r name x y w h; do
    [ -n "$w" ] || continue
    [ -n "$first" ] || {
      first="$x $y $w $h"
      first_name="$name"
    }
    if [ "$rx" -ge "$x" ] && [ "$rx" -lt $((x + w)) ] &&
      [ "$ry" -ge "$y" ] && [ "$ry" -lt $((y + h)) ]; then
      first="$x $y $w $h"
      first_name="$name"
      break
    fi
  done < <(_popup_displays)
  [ -n "$first" ] || return 1
  read -r POPUP_DISPLAY_X POPUP_DISPLAY_Y POPUP_DISPLAY_W POPUP_DISPLAY_H <<< "$first"
  # 没有 xrandr 时不知道显示器名字：留空，输出里就不带 -monitor
  [ "$first_name" = "-" ] && first_name=""
  POPUP_DISPLAY_NAME="$first_name"
}

# 每行 "名字 x y w h"；没有 xrandr 时退回 xdotool 的整屏尺寸（单屏语义）
_popup_displays() {
  local name geo w h
  if command -v xrandr > /dev/null 2>&1; then
    # --current 只列已连接与当前模式（--query 还要枚举所有模式，10ms vs 2ms）
    while read -r name geo; do
      [[ $geo =~ ^([0-9]+)x([0-9]+)([+-][0-9]+)([+-][0-9]+)$ ]] || continue
      # 顺序是 name x y w h；坐标带符号（xrandr 列显示器在原点左上时是负值）
      printf '%s %s %s %s %s\n' "$name" "${BASH_REMATCH[3]}" "${BASH_REMATCH[4]}" "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
    done < <(xrandr --current 2> /dev/null |
      awk '$2 == "connected" { for (i = 3; i <= NF; i++) if ($i ~ /^[0-9]+x[0-9]+[+-][0-9]+[+-][0-9]+$/) { print $1, $i; break } }')
    return 0
  fi
  [ -n "${DISPLAY:-}" ] || return 0
  command -v xdotool > /dev/null 2>&1 || return 0
  read -r w h <<< "$(xdotool getdisplaygeometry 2> /dev/null)" || return 0
  case "${w:-}${h:-}" in '' | *[!0-9]*) return 0 ;; esac
  printf '%s %s %s %s %s\n' "-" 0 0 "$w" "$h"
}

popup_theme_str() {
  printf 'window { location: %s; anchor: %s; width: %spx; x-offset: %spx; y-offset: %spx; }\n' \
    "$POPUP_LOC" "$POPUP_LOC" "$POPUP_W" "$POPUP_OX" "$POPUP_OY"
}

popup_rofi_args() {
  printf '%s\n' -theme-str
  popup_theme_str
  if [ -n "$POPUP_DISPLAY_NAME" ]; then
    printf '%s\n' -monitor "$POPUP_DISPLAY_NAME"
  fi
}

ui_popup_cli() {
  args.init "弹窗定位：按 polybar 的实际位置给 rofi 输出 -theme-str（给插件用）"
  args.add_options "width" "" "弹窗宽度（px，必填；会写进输出的主题片段）" "VALUE"
  args.add_options "side" "" "键盘唤起（指针不在 bar 上）时以 bar 的哪一端为中心：left|right" "VALUE"
  args.add_options "gap" "" "与 bar 之间的间距（默认取 bspwm window_gap 的一半）" "VALUE"
  args.add_options "argv" "a" "逐行输出 rofi 参数（含 -theme-str 与 -monitor）"
  args.process "$@"

  local width side gap bspwm_gap
  width="$(args.get "--width" || true)"
  case "$width" in
    '' | *[!0-9]*)
      console.stderr "omakase ui-popup: 需要 --width <px>"
      return 1
      ;;
  esac
  side="$(args.get "--side" || true)"
  case "$side" in
    '' | left | right) ;;
    *)
      console.stderr "omakase ui-popup: --side 只支持 left 或 right"
      return 1
      ;;
  esac

  # 边距跟 bspwm 一致：页边用 window_gap，跟 bar 之间用一半（读不到时用全局里的兜底值）
  if bspwm_gap="$(_popup_bspwm_gap)"; then
    POPUP_MARGIN="$bspwm_gap"
    POPUP_GAP=$((bspwm_gap / 2))
  fi
  gap="$(args.get "--gap" || true)"
  case "$gap" in '' | *[!0-9]*) ;; *) POPUP_GAP="$gap" ;; esac

  POPUP_W="$width"
  POPUP_SIDE="${side:-right}"

  _popup_pointer
  _popup_bar || true

  local ref_x ref_y
  if [ "$POPUP_BAR_W" -gt 0 ]; then
    ref_x=$((POPUP_BAR_X + POPUP_BAR_W / 2))
    ref_y=$((POPUP_BAR_Y + POPUP_BAR_H / 2))
  else
    ref_x="${POPUP_PTR_X:-0}"
    ref_y="${POPUP_PTR_Y:-0}"
  fi

  _popup_display_for "$ref_x" "$ref_y" || return 0

  # 没找到 bar（polybar 没跑）时把整条显示器宽度当 bar，弹窗落在屏幕顶部下方
  if [ "$POPUP_BAR_W" -eq 0 ]; then
    POPUP_BAR_X="$POPUP_DISPLAY_X"
    POPUP_BAR_Y="$POPUP_DISPLAY_Y"
    POPUP_BAR_W="$POPUP_DISPLAY_W"
    POPUP_BAR_H=0
  fi

  popup_compute
  if args.has "-a" "--argv"; then
    popup_rofi_args
  else
    popup_theme_str
  fi
}
