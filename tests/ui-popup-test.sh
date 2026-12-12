#!/usr/bin/env bash
# 弹窗定位：横向以点击点为中心（太靠边夹回屏内）、纵向贴 bar（顶/底）、无图形会话时静默

set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

source "$OMAKASE_HOME/lib/core/import.sh"
source "$OMAKASE_HOME/lib/ui-popup.sh"

# 基线：单屏 3440x1440，bar 在顶部 (10,5) 3420x36
popup_setup() {
  POPUP_W=400 POPUP_SIDE=right POPUP_MARGIN=10 POPUP_GAP=5
  POPUP_BAR_X=10 POPUP_BAR_Y=5 POPUP_BAR_W=3420 POPUP_BAR_H=36
  POPUP_DISPLAY_NAME=DP-0
  POPUP_DISPLAY_X=0 POPUP_DISPLAY_Y=0 POPUP_DISPLAY_W=3440 POPUP_DISPLAY_H=1440
  POPUP_PTR_X="" POPUP_PTR_Y=""
}

echo "纵向：贴 bar"
popup_setup
popup_compute
eq "location 是 north west" "north west" "$POPUP_LOC"
eq "纵向紧贴 bar 下方（36 高 + 5 间距 = window_gap/2）" "46" "$POPUP_OY"

popup_setup
POPUP_BAR_Y=1399
popup_compute
eq "bar 在底部 -> location 换 south west" "south west" "$POPUP_LOC"
eq "偏移 = 目标底边 - 显示器高度" "-46" "$POPUP_OY"

popup_setup
POPUP_GAP=15
popup_compute
eq "间距可调（--gap 15）" "56" "$POPUP_OY"

echo "横向：以点击点为中心"
popup_setup
POPUP_PTR_X=700 POPUP_PTR_Y=20
popup_compute
eq "中心对点击点" "500" "$POPUP_OX"

popup_setup
POPUP_PTR_X=1600 POPUP_PTR_Y=20
popup_compute
eq "与点在屏幕哪一侧无关" "1400" "$POPUP_OX"

echo "太靠边时往中间挤，但留出与屏幕边的间距"
popup_setup
POPUP_PTR_X=100 POPUP_PTR_Y=20
popup_compute
eq "左边贴屏时夹到 bar 左边距处" "10" "$POPUP_OX"

popup_setup
POPUP_PTR_X=3380 POPUP_PTR_Y=20
popup_compute
eq "右边贴屏时留出右边距" "3030" "$POPUP_OX"

popup_setup
POPUP_W=400 POPUP_BAR_X=10 POPUP_BAR_W=200
POPUP_PTR_X=110 POPUP_PTR_Y=20
popup_compute
eq "弹窗比 bar 宽也不抛屏" "10" "$POPUP_OX"

popup_setup
POPUP_PTR_X=100 POPUP_PTR_Y=20
POPUP_BAR_X=0 POPUP_BAR_W=3440
popup_compute
eq "页边距与 bar 在哪无关，恒为 window_gap" "10" "$POPUP_OX"

echo "指针不在 bar 上（键盘唤起）时以 bar 端部为中心"
popup_setup
POPUP_PTR_X=900 POPUP_PTR_Y=800
POPUP_SIDE=left
popup_compute
eq "以 bar 左边缘为中心（-200 后夹到左边距）" "10" "$POPUP_OX"

popup_setup
POPUP_PTR_X=900 POPUP_PTR_Y=800
POPUP_SIDE=right
popup_compute
eq "以 bar 右边缘为中心（3430-200，夹到右边距内）" "3030" "$POPUP_OX"

echo "第二块显示器：输出是显示器相对坐标"
popup_setup
POPUP_DISPLAY_NAME=HDMI-1
POPUP_DISPLAY_X=3440 POPUP_DISPLAY_Y=0 POPUP_DISPLAY_W=1920 POPUP_DISPLAY_H=1080
POPUP_BAR_X=3450 POPUP_BAR_Y=5 POPUP_BAR_W=1900 POPUP_BAR_H=36
POPUP_PTR_X=4400 POPUP_PTR_Y=20
popup_compute
eq "点击点换算到本显示器" "760" "$POPUP_OX"
eq "纵向也相对本显示器" "46" "$POPUP_OY"

echo "主题片段"
popup_setup
POPUP_PTR_X=1600 POPUP_PTR_Y=20
popup_compute
eq "片段含位置与宽度" "window { location: north west; anchor: north west; width: 400px; x-offset: 1400px; y-offset: 46px; }" \
  "$(popup_theme_str)"

echo "多屏时 argv 带 -monitor"
out="$(popup_rofi_args)"
has "带 -theme-str" "$out" "-theme-str"
has "带 -monitor DP-0" "$out" "-monitor
DP-0"

echo "取值来源：bspwm 的 window_gap"
(
  unset DISPLAY
  _popup_bspwm_gap && bad "无会话时不应读到 window_gap" || ok "无会话时 _popup_bspwm_gap 返回非 0"
)

echo "没有图形会话时什么都取不到"
(
  unset DISPLAY WAYLAND_DISPLAY
  _popup_pointer
  eq "指针为空" "" "$POPUP_PTR_X"
  _popup_bar && bad "无会话时不应找到 bar" || ok "无会话时 _popup_bar 返回非 0"
)

finish
