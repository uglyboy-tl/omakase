#!/usr/bin/env bash
# ui-polybar-popup.sh - 弹窗定位：让 rofi 跟着 polybar 的实际位置走
#
# 位置全部从别处现读，不写死：
#   纵向：bar 的几何（顶部就贴下面、底部就贴上面）
#   横向：点击点居中 —— polybar 不对外暴露模块坐标（click-left 与 %{A1:} 都只给按钮号），
#         点击瞬间指针必然落在被点的模块内，这是唯一不用猜模块宽度的横向信息源。
#   边距：取 bspwm 的 window_gap —— 页面边距用整值（跟 bspwm 的窗口一致），
#         弹窗与 bar 之间用一半（比 bspwm 的缝隙小，让人看出它是从 bar 上长出来的）。
# 太靠边时夹取到显示器内，永不抛出屏幕；指针不在 bar 上时退到 bar 右端作为中心点。
#
# 直接启动 rofi：<theme.rasi> [--width <px>] -- <rofi 参数...>。
# 宽度默认读主题顶层 window 的直接 width: <N>px；--width 用于动态宽度（按项数算宽度时）。
# 无图形会话或取不到几何时仍启动 rofi，只是不加定位参数，落到主题里的默认位置。
#
# 三路采集（bspc / xdotool / xrandr）互不依赖，用进程替换并行跑，
# 读 fd 时才等；每路只输出原始文本，解析统一放父进程（子 shell 改不了全局量）。

import core/args core/console

# popup_compute 的输入输出都是全局量：坐标用根窗口绝对坐标，输出是显示器相对坐标。
# MARGIN / GAP 的初始值是 bspwm 读不到时的兜底（cli 里会用 bspc 的值覆盖）。
declare -g POPUP_W=0 POPUP_MARGIN=10 POPUP_GAP=5
declare -g POPUP_BAR_X=0 POPUP_BAR_Y=0 POPUP_BAR_W=0 POPUP_BAR_H=0
declare -g POPUP_DISPLAY_NAME="" POPUP_DISPLAY_X=0 POPUP_DISPLAY_Y=0 \
  POPUP_DISPLAY_W=0 POPUP_DISPLAY_H=0
declare -g POPUP_PTR_X="" POPUP_PTR_Y=""
declare -g POPUP_LOC="north west" POPUP_OX=0 POPUP_OY=0 POPUP_GAP_RAW=""
declare -g -a POPUP_DISPLAYS=()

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
    anchor_x=$((POPUP_BAR_X + POPUP_BAR_W))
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

# --- 采集：只出原始文本，供并行跑 ---

_popup_gap_raw() {
  [ -n "${DISPLAY:-}" ] || return 0
  command -v bspc > /dev/null 2>&1 || return 0
  bspc config window_gap 2> /dev/null
}

# 一次调用同时拿窗口列表与几何：xdotool 会把子命令串联，输出依次拼接
_popup_bars_raw() {
  [ -n "${DISPLAY:-}" ] || return 0
  command -v xdotool > /dev/null 2>&1 || return 0
  xdotool search --onlyvisible --class Polybar getwindowgeometry --shell %@ 2> /dev/null
}

_popup_pointer_raw() {
  [ -n "${DISPLAY:-}" ] || return 0
  command -v xdotool > /dev/null 2>&1 || return 0
  xdotool getmouselocation --shell 2> /dev/null
}

_popup_displays_raw() {
  if command -v xrandr > /dev/null 2>&1; then
    xrandr --current 2> /dev/null
  elif [ -n "${DISPLAY:-}" ] && command -v xdotool > /dev/null 2>&1; then
    # 没 xrandr 时退回整屏尺寸（单屏语义），输出是 "w h"
    xdotool getdisplaygeometry 2> /dev/null
  fi
}

# --- 解析：读 stdin，一遍扫完 ---

_popup_parse_pointer() {
  POPUP_PTR_X="" POPUP_PTR_Y=""
  local line
  while IFS= read -r line; do
    case "$line" in
      X=*) POPUP_PTR_X="${line#*=}" ;;
      Y=*) POPUP_PTR_Y="${line#*=}" ;;
    esac
  done
  case "$POPUP_PTR_X$POPUP_PTR_Y" in
    '' | *[!0-9]*) POPUP_PTR_X="" POPUP_PTR_Y="" ;;
  esac
}

# stdin 是 xdotool 串联输出的多组 WINDOW/X/Y/WIDTH/HEIGHT；指针落在哪个窗口就以它为准
_popup_parse_bars() {
  POPUP_BAR_X=0 POPUP_BAR_Y=0 POPUP_BAR_W=0 POPUP_BAR_H=0
  local line x="" y="" w="" h="" found=""
  while IFS= read -r line; do
    case "$line" in
      WINDOW=*) x="" y="" w="" h="" ;;
      X=*) x="${line#*=}" ;;
      Y=*) y="${line#*=}" ;;
      WIDTH=*) w="${line#*=}" ;;
      HEIGHT=*)
        h="${line#*=}"
        # bar 可能落在负坐标的显示器上，这里只判非空，数字校验交给下面的算术
        [ -n "$x" ] && [ -n "$y" ] && [ -n "$w" ] && [ -n "$h" ] || continue
        [ -n "$found" ] || found="$x $y $w $h"
        if [ -n "$POPUP_PTR_X" ] && [ -n "$POPUP_PTR_Y" ] &&
          [ "$POPUP_PTR_X" -ge "$x" ] && [ "$POPUP_PTR_X" -lt $((x + w)) ] &&
          [ "$POPUP_PTR_Y" -ge "$y" ] && [ "$POPUP_PTR_Y" -lt $((y + h)) ]; then
          found="$x $y $w $h"
          break
        fi
        ;;
    esac
  done
  [ -n "$found" ] || return 1
  read -r POPUP_BAR_X POPUP_BAR_Y POPUP_BAR_W POPUP_BAR_H <<< "$found"
}

# stdin 是 xrandr --current，或 xdotool getdisplaygeometry 的 "w h"；结果进 POPUP_DISPLAYS
_popup_parse_displays() {
  POPUP_DISPLAYS=()
  local name state rest tok
  while read -r name state rest; do
    if [ -z "$rest" ] && [[ $name =~ ^[0-9]+$ ]] && [[ $state =~ ^[0-9]+$ ]]; then
      POPUP_DISPLAYS+=("- 0 0 $name $state")
      continue
    fi
    [ "$state" = connected ] || continue
    for tok in $rest; do
      if [[ $tok =~ ^([0-9]+)x([0-9]+)([+-][0-9]+)([+-][0-9]+)$ ]]; then
        POPUP_DISPLAYS+=("$name ${BASH_REMATCH[3]} ${BASH_REMATCH[4]} ${BASH_REMATCH[1]} ${BASH_REMATCH[2]}")
        break
      fi
    done
  done
}

# 参考点（bar 中心，没 bar 就用指针）落在哪个显示器上；用 _popup_parse_displays 的结果
_popup_display_for() { # <x> <y>
  POPUP_DISPLAY_NAME="" POPUP_DISPLAY_X=0 POPUP_DISPLAY_Y=0 POPUP_DISPLAY_W=0 POPUP_DISPLAY_H=0
  local rx="$1" ry="$2" line name x y w h first="" first_name=""
  for line in "${POPUP_DISPLAYS[@]}"; do
    read -r name x y w h <<< "$line"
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
  done
  [ -n "$first" ] || return 1
  read -r POPUP_DISPLAY_X POPUP_DISPLAY_Y POPUP_DISPLAY_W POPUP_DISPLAY_H <<< "$first"
  # 没有 xrandr 时不知道显示器名字：留空，输出里就不带 -monitor
  [ "$first_name" = "-" ] && first_name=""
  POPUP_DISPLAY_NAME="$first_name"
}

# --- 组合步骤：cli 只按顺序调用它们 ---

# 三路并行采集 + 解析，结果落在 POPUP_PTR_* / POPUP_BAR_* / POPUP_DISPLAYS / POPUP_GAP_RAW
_popup_probe() {
  POPUP_GAP_RAW=""
  exec 3< <(_popup_gap_raw)
  exec 4< <(_popup_pointer_raw)
  exec 5< <(_popup_bars_raw)
  exec 6< <(_popup_displays_raw)

  IFS= read -r POPUP_GAP_RAW <&3 || POPUP_GAP_RAW=""
  exec 3<&-
  _popup_parse_pointer <&4
  _popup_parse_bars <&5 || true
  _popup_parse_displays <&6
  exec 4<&- 5<&- 6<&-
}

# 边距跟 bspwm 一致：页边用 window_gap，跟 bar 之间用一半
_popup_apply_gap() {
  case "$POPUP_GAP_RAW" in
    '' | *[!0-9]*) ;;
    *)
      POPUP_MARGIN="$POPUP_GAP_RAW"
      POPUP_GAP=$((POPUP_GAP_RAW / 2))
      ;;
  esac
}

# 参考点（bar 中心，没 bar 就用指针）选显示器；没 bar 时把整条显示器宽度当 bar
_popup_pick_display() {
  local ref_x ref_y
  if [ "$POPUP_BAR_W" -gt 0 ]; then
    ref_x=$((POPUP_BAR_X + POPUP_BAR_W / 2))
    ref_y=$((POPUP_BAR_Y + POPUP_BAR_H / 2))
  else
    ref_x="${POPUP_PTR_X:-0}"
    ref_y="${POPUP_PTR_Y:-0}"
  fi
  _popup_display_for "$ref_x" "$ref_y" || return 1

  if [ "$POPUP_BAR_W" -eq 0 ]; then
    POPUP_BAR_X="$POPUP_DISPLAY_X"
    POPUP_BAR_Y="$POPUP_DISPLAY_Y"
    POPUP_BAR_W="$POPUP_DISPLAY_W"
    POPUP_BAR_H=0
  fi
}

# --- 单跑入口（测试与独立调用用；cli 里走并行版）---

# bspwm 的 window_gap：页边距与跟 bar 的间距都从它派生，不在本文件写死
_popup_bspwm_gap() {
  local gap
  [ -n "${DISPLAY:-}" ] || return 1
  command -v bspc > /dev/null 2>&1 || return 1
  gap="$(_popup_gap_raw)" || return 1
  case "$gap" in '' | *[!0-9]*) return 1 ;; esac
  printf '%s' "$gap"
}

_popup_pointer() {
  POPUP_PTR_X="" POPUP_PTR_Y=""
  [ -n "${DISPLAY:-}" ] || return 0
  command -v xdotool > /dev/null 2>&1 || return 0
  local out
  out="$(_popup_pointer_raw)" || return 0
  _popup_parse_pointer <<< "$out"
}

_popup_bar() {
  POPUP_BAR_X=0 POPUP_BAR_Y=0 POPUP_BAR_W=0 POPUP_BAR_H=0
  [ -n "${DISPLAY:-}" ] || return 1
  command -v xdotool > /dev/null 2>&1 || return 1
  local out
  out="$(_popup_bars_raw)" || return 1
  [ -n "$out" ] || return 1
  _popup_parse_bars <<< "$out"
}

_popup_displays() {
  local out
  out="$(_popup_displays_raw)"
  [ -n "$out" ] || return 0
  _popup_parse_displays <<< "$out"
}

# 读 rasi 顶层 window 块里的直接 width: <N>px；注释与嵌套选择器的 width 不算
_popup_theme_width() { # <rasi>
  local file="$1" width
  [ -r "$file" ] || return 1
  width=$(awk '
    function trim(s) {
      gsub(/^[ \t\r\n]+|[ \t\r\n]+$/, "", s)
      return s
    }
    function take_width(s,   v) {
      s = trim(s)
      if (s !~ /^width[ \t]*:[ \t]*[0-9]+px$/) return 0
      sub(/^width[ \t]*:[ \t]*/, "", s)
      sub(/px$/, "", s)
      found = s + 0
      return 1
    }
    {
      line = $0
      outline = ""
      for (i = 1; i <= length(line); i++) {
        c = substr(line, i, 1); d = substr(line, i, 2)
        if (comment) {
          if (d == "*/") { comment = 0; i++ }
          continue
        }
        if (str) {
          outline = outline c
          if (c == "\\") { i++; outline = outline substr(line, i, 1); continue }
          if (c == "\"") str = 0
          continue
        }
        if (c == "\"") { str = 1; outline = outline c; continue }
        if (c == "/" && d == "/*") { comment = 1; i++; continue }
        if (c == "/" && d == "//") break
        outline = outline c
      }
      if (trim(outline) !~ /^@import/) text = text outline "\n"
    }
    END {
      depth = 0; win = 0; sel = ""; decl = ""; found = ""
      for (i = 1; i <= length(text); i++) {
        c = substr(text, i, 1)
        if (depth == 0) {
          if (c == "{") {
            win = (trim(sel) == "window"); sel = ""; decl = ""; depth = 1
          } else if (c == ";") sel = ""
          else sel = sel c
          continue
        }
        if (c == "{") { depth++; continue }
        if (c == "}") {
          if (win && depth == 1 && take_width(decl)) { print found; exit 0 }
          depth--
          if (depth == 0) win = 0
          decl = ""
          continue
        }
        if (win && depth == 1) {
          if (c == ";") {
            if (take_width(decl)) { print found; exit 0 }
            decl = ""
          } else decl = decl c
        }
      }
      exit 1
    }
  ' "$file") || return 1
  case "$width" in '' | *[!0-9]*) return 1 ;; esac
  [ "$width" -gt 0 ] || return 1
  printf '%s' "$width"
}

popup_theme_str() {
  printf 'window { location: %s; anchor: %s; width: %spx; x-offset: %spx; y-offset: %spx; }\n' \
    "$POPUP_LOC" "$POPUP_LOC" "$POPUP_W" "$POPUP_OX" "$POPUP_OY"
}

ui_polybar_popup_cli() {
  args.init "弹窗：按 polybar 的实际位置直接启动 rofi（主题须在 window 里直接写 width: <N>px）"
  args.add_options "ARG" "theme.rasi" "rofi 主题文件（读其中顶层 window 的 width）"
  args.add_options "width" "" "覆盖主题宽度（px；动态宽度时用）" "VALUE"
  args.add_options "NOTICE" "用 -- 分隔并原样转发后面的 rofi 参数"
  args.process "$@"

  local _args_name theme="" width=""
  args.args _args_name
  declare -n pos="$_args_name"
  theme="${pos[0]:-}"
  local -a rofi_extra=("${pos[@]:1}")
  if [ -z "$theme" ]; then
    console.stderr "omakase ui-polybar-popup: 需要 <theme.rasi>（用 -- 分隔 rofi 参数）"
    return 1
  fi
  args.get.into width "--width" || true
  if args.has "--width"; then
    case "$width" in
      '' | *[!0-9]*)
        console.stderr "omakase ui-polybar-popup: --width 必须是正整数：$width"
        return 1
        ;;
    esac
    width=$((10#$width))
    if [ "$width" -le 0 ]; then
      console.stderr "omakase ui-polybar-popup: --width 必须是正整数：$width"
      return 1
    fi
  elif ! width=$(_popup_theme_width "$theme"); then
    console.stderr "omakase ui-polybar-popup: 读取不到宽度（需在 window 里直接写 width: <N>px）：$theme"
    return 1
  fi
  POPUP_W="$width"

  _popup_probe
  _popup_apply_gap
  local -a cmd=(rofi -theme "$theme")
  if _popup_pick_display; then
    popup_compute
    cmd+=(-theme-str "$(popup_theme_str)")
    if [ -n "$POPUP_DISPLAY_NAME" ]; then
      cmd+=(-monitor "$POPUP_DISPLAY_NAME")
    fi
  fi
  exec "${cmd[@]}" ${rofi_extra[@]+"${rofi_extra[@]}"}
}
