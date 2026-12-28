"""弹窗定位：横向以点击点居中并夹回屏内、纵向贴 bar、无会话时静默。

`popup_compute` 的输入输出都是全局量（POPUP_*），只能走 sh()；坐标全是整数，
所以每步都断言具体数值。基线：单屏 3440x1440，bar 在顶部 (10,5) 3420x36。
"""

from __future__ import annotations

import pytest

PRELUDE = 'source "$OMAKASE_HOME/plugins/popup/popup"\n'

BASELINE = {
    "POPUP_W": "400",
    "POPUP_MARGIN": "10",
    "POPUP_GAP": "5",
    "POPUP_BAR_X": "10",
    "POPUP_BAR_Y": "5",
    "POPUP_BAR_W": "3420",
    "POPUP_BAR_H": "36",
    "POPUP_DISPLAY_NAME": "DP-0",
    "POPUP_DISPLAY_X": "0",
    "POPUP_DISPLAY_Y": "0",
    "POPUP_DISPLAY_W": "3440",
    "POPUP_DISPLAY_H": "1440",
    "POPUP_PTR_X": "",
    "POPUP_PTR_Y": "",
}


def compute(sh, **overrides) -> tuple[str, str, str]:
    """按基线设置 POPUP_*，跑 popup_compute，返回 (location, x-offset, y-offset)。"""
    values = {**BASELINE, **{k: str(v) for k, v in overrides.items()}}
    assigns = "\n".join(f"{k}={v}" for k, v in values.items())
    code = f'{PRELUDE}{assigns}\npopup_compute\nprintf \'%s|%s|%s\' "$POPUP_LOC" "$POPUP_OX" "$POPUP_OY"'
    out = sh(code).assert_rc(0).out
    return tuple(out.split("|"))


@pytest.mark.parametrize(
    "bar_y,overrides,expected",
    [
        # bar 在顶部：贴 bar 下方（36 高 + 5 间距 = window_gap/2）
        (5, {}, ("north west", "46")),
        # bar 在底部：改 south 锚点，偏移量相对显示器底边
        (1399, {}, ("south west", "-46")),
        # 间距可调
        (5, {"POPUP_GAP": 15}, ("north west", "56")),
    ],
)
def test_vertical_anchors(sh, bar_y: int, overrides: dict, expected: tuple[str, str]):
    # 只看纵向：指针没数据时横向退到 bar 右边缘，那是另一条用例的事
    loc, _x, y = compute(sh, POPUP_BAR_Y=bar_y, **overrides)
    assert (loc, y) == expected


@pytest.mark.parametrize(
    "ptr_x,expected_x",
    [
        (700, "500"),  # 中心对点击点
        (1600, "1400"),  # 与点在屏幕哪一侧无关
        (100, "10"),  # 左边贴屏：夹到 bar 左边距
        (3380, "3030"),  # 右边贴屏：留出右边距
    ],
)
def test_horizontal_centers_on_pointer(sh, ptr_x: int, expected_x: str):
    loc, x, _ = compute(sh, POPUP_PTR_X=ptr_x, POPUP_PTR_Y=20)
    assert (loc, x) == ("north west", expected_x)


def test_wide_popup_never_leaves_the_left_edge(sh):
    """弹窗比 bar 还宽时以左边为界：宁可溢出右边也不出左边。"""
    loc, x, _ = compute(sh, POPUP_BAR_W=200, POPUP_PTR_X=110, POPUP_PTR_Y=20)
    assert x == "10", loc


def test_margin_is_window_gap_regardless_of_bar_position(sh):
    loc, x, _ = compute(sh, POPUP_BAR_X=0, POPUP_BAR_W=3440, POPUP_PTR_X=100, POPUP_PTR_Y=20)
    assert x == "10", loc


def test_pointer_outside_bar_uses_bar_right_edge(sh):
    loc, x, _ = compute(sh, POPUP_PTR_X=900, POPUP_PTR_Y=800)
    assert x == "3030", loc


def test_second_display_is_relative_to_itself(sh):
    loc, x, y = compute(
        sh,
        POPUP_DISPLAY_NAME="HDMI-1",
        POPUP_DISPLAY_X=3440,
        POPUP_DISPLAY_W=1920,
        POPUP_DISPLAY_H=1080,
        POPUP_BAR_X=3450,
        POPUP_BAR_W=1900,
        POPUP_PTR_X=4400,
        POPUP_PTR_Y=20,
    )
    assert (loc, x, y) == ("north west", "760", "46")


def test_theme_str_shape(sh):
    code = (
        f"{PRELUDE}\n"
        + "\n".join(
            f"{k}={v}" for k, v in {**BASELINE, "POPUP_PTR_X": 1600, "POPUP_PTR_Y": 20}.items()
        )
        + "\npopup_compute\npopup_theme_str"
    )
    r = sh(code).assert_rc(0)
    assert r.out.strip() == (
        "window { location: north west; anchor: north west; width: 400px; "
        "x-offset: 1400px; y-offset: 46px; }"
    ), r


def test_pick_display_rejects_small_window(sh):
    code = f"""{PRELUDE}
POPUP_DISPLAYS=("DP-0 0 0 3440 1440")
POPUP_BAR_X=100 POPUP_BAR_Y=100 POPUP_BAR_W=800 POPUP_BAR_H=600
POPUP_PTR_X=700 POPUP_PTR_Y=200
_popup_pick_display
printf '%s,%s,%s,%s' "$POPUP_BAR_X" "$POPUP_BAR_Y" "$POPUP_BAR_W" "$POPUP_BAR_H"
"""
    assert sh(code).assert_rc(0).out == "0,0,3440,0"


def test_pick_display_rejects_too_tall_window(sh):
    code = f"""{PRELUDE}
POPUP_DISPLAYS=("DP-0 0 0 3440 1440")
POPUP_BAR_X=0 POPUP_BAR_Y=0 POPUP_BAR_W=3440 POPUP_BAR_H=800
POPUP_PTR_X=700 POPUP_PTR_Y=200
_popup_pick_display
printf '%s,%s,%s,%s' "$POPUP_BAR_X" "$POPUP_BAR_Y" "$POPUP_BAR_W" "$POPUP_BAR_H"
"""
    assert sh(code).assert_rc(0).out == "0,0,3440,0"


def test_pick_display_filters_on_pointer_display(sh):
    code = f"""{PRELUDE}
POPUP_DISPLAYS=("DP-0 0 0 3440 1440" "HDMI-1 3440 0 1920 1080")
POPUP_BAR_X=0 POPUP_BAR_Y=0 POPUP_BAR_W=5000 POPUP_BAR_H=800
POPUP_PTR_X=4000 POPUP_PTR_Y=100
_popup_pick_display
printf '%s,%s,%s,%s,%s' "$POPUP_DISPLAY_NAME" "$POPUP_BAR_X" "$POPUP_BAR_Y" "$POPUP_BAR_W" "$POPUP_BAR_H"
"""
    assert sh(code).assert_rc(0).out == "HDMI-1,3440,0,1920,0"


def test_without_graphical_session_nothing_is_collected(sh):
    code = f"""{PRELUDE}
unset DISPLAY WAYLAND_DISPLAY
_popup_bspwm_gap || printf 'no-gap;'
_popup_bar || printf 'no-bar;'
_popup_pointer
printf 'ptr=[%s]' "$POPUP_PTR_X"
"""
    r = sh(code).assert_rc(0)
    assert r.out == "no-gap;no-bar;ptr=[]", r
