"""弹窗定位的采集解析与选择逻辑。

这些函数从 stdin 读别处命令的输出（xrandr / xdotool / bspc），结果写全局量：
外部输出解析是最容易写错的地方，所以用固定样本直接喂。
"""

from __future__ import annotations

import pytest

PRELUDE = 'source "$OMAKASE_HOME/plugins/popup/popup"\n'

XRANDR = """Screen 0: minimum 8 x 8, current 3440 x 1440, maximum 16384 x 16384
DP-0 connected primary 2560x1440+0+0 (normal left inverted right x axis y axis) 800mm x 450mm
   2560x1440     60.00 +
HDMI-1 connected 880x600+2560+0 (normal left inverted right x axis y axis) 500mm x 300mm
   880x600       60.00*
DP-1 disconnected (normal left inverted right x axis y axis)
"""


def run(sh, code: str, stdin: str = "") -> str:
    return sh(PRELUDE + code, stdin=stdin).assert_rc(0).out


def test_parse_displays_from_xrandr(sh):
    out = run(
        sh,
        '_popup_parse_displays\nprintf "%s|" "${POPUP_DISPLAYS[@]}"',
        XRANDR,
    )
    # 名字 x y w h；disconnected 的不进列表
    assert out == "DP-0 +0 +0 2560 1440|HDMI-1 +2560 +0 880 600|", out


def test_parse_displays_from_xdotool_fallback(sh):
    """没有 xrandr 时 xdotool getdisplaygeometry 只给 "w h"，显示器名留空。"""
    out = run(sh, '_popup_parse_displays\nprintf "%s|" "${POPUP_DISPLAYS[@]}"', "3440 1440\n")
    assert out == "- 0 0 3440 1440|", out


def test_parse_pointer(sh):
    out = run(
        sh,
        '_popup_parse_pointer\nprintf "%s,%s" "$POPUP_PTR_X" "$POPUP_PTR_Y"',
        "WINDOW=1\nSCREEN=0\nX=700\nY=20\n",
    )
    assert out == "700,20", out


def test_parse_pointer_rejects_garbage(sh):
    out = run(
        sh,
        '_popup_parse_pointer\nprintf "[%s][%s]" "$POPUP_PTR_X" "$POPUP_PTR_Y"',
        "X=abc\nY=12\n",
    )
    assert out == "[][]", out


def test_parse_bar_reads_geometry(sh):
    out = run(
        sh,
        '_popup_parse_bar\nprintf "%s %s %s %s" "$POPUP_BAR_X" "$POPUP_BAR_Y" "$POPUP_BAR_W" "$POPUP_BAR_H"',
        "WINDOW=1\nX=10\nY=-5\nWIDTH=3420\nHEIGHT=36\n",
    )
    assert out == "10 -5 3420 36", out


@pytest.mark.parametrize(
    "text",
    [
        "",
        "WINDOW=1\nX=abc\nY=5\nWIDTH=3420\nHEIGHT=36\n",
        "X=10\nY=5\nWIDTH=3420\n",
        "X=10\nY=5\nWIDTH=-1\nHEIGHT=36\n",
    ],
)
def test_parse_bar_rejects_bad_geometry(sh, text: str):
    sh(PRELUDE + "_popup_parse_bar", stdin=text).assert_rc(1)


def test_bar_raw_extracts_pointer_window(sh, box, script):
    script(
        "xdotool",
        """case "$1" in
  getmouselocation) printf 'X=700\\nY=20\\nSCREEN=0\\nWINDOW=123\\n' ;;
  getwindowgeometry) printf 'WINDOW=123\\nX=10\\nY=5\\nWIDTH=3420\\nHEIGHT=36\\n' ;;
esac
""",
    )
    r = sh(PRELUDE + "DISPLAY=:0 _popup_bar_raw").assert_rc(0)
    assert r.out_lines == ["WINDOW=123", "X=10", "Y=5", "WIDTH=3420", "HEIGHT=36"], r


@pytest.mark.parametrize("loc", ["WINDOW=abc", "WINDOW=0", ""])
def test_bar_raw_ignores_missing_or_invalid_window(sh, box, script, loc: str):
    script("xdotool", f"printf '{loc}\\n'\n")
    r = sh(PRELUDE + "DISPLAY=:0 _popup_bar_raw").assert_rc(0)
    assert r.out == "", r


DISPLAYS = ["DP-0 +0 +0 2560 1440", "HDMI-1 +2560 +0 880 600"]


def test_display_for_picks_the_monitor_under_the_point(sh):
    out = run(
        sh,
        "POPUP_DISPLAYS=(" + " ".join(f'"{d}"' for d in DISPLAYS) + ")\n"
        "_popup_display_for 2600 10\n"
        'printf "%s %s %s" "$POPUP_DISPLAY_NAME" "$POPUP_DISPLAY_X" "$POPUP_DISPLAY_W"',
    )
    assert out == "HDMI-1 +2560 880", out


def test_display_for_without_xrandr_has_no_name(sh):
    """xdotool 回退时显示器名是 "-"，输出里就不该带 -monitor。"""
    out = run(
        sh,
        'POPUP_DISPLAYS=("- 0 0 3440 1440")\n_popup_display_for 100 100\nprintf "[%s]" "$POPUP_DISPLAY_NAME"',
    )
    assert out == "[]", out


def test_apply_gap_uses_window_gap(sh):
    out = run(
        sh,
        'POPUP_GAP_RAW=20\n_popup_apply_gap\nprintf "%s %s" "$POPUP_MARGIN" "$POPUP_GAP"',
    )
    assert out == "20 10", f"页边用整值、与 bar 之间用一半：{out}"


def test_apply_gap_ignores_non_numeric(sh):
    out = run(
        sh,
        'POPUP_MARGIN=10 POPUP_GAP=5\nPOPUP_GAP_RAW=x\n_popup_apply_gap\nprintf "%s %s" "$POPUP_MARGIN" "$POPUP_GAP"',
    )
    assert out == "10 5", out


def test_pick_display_widens_bar_when_none_found(sh):
    """没有 bar 时把整条显示器宽度当 bar：指针居中在整屏上。"""
    out = run(
        sh,
        'POPUP_DISPLAYS=("DP-0 0 0 3440 1440")\n'
        "POPUP_BAR_W=0 POPUP_PTR_X=100 POPUP_PTR_Y=800\n"
        '_popup_pick_display\nprintf "%s %s %s" "$POPUP_BAR_X" "$POPUP_BAR_Y" "$POPUP_BAR_W"',
    )
    assert out == "0 0 3440", out


@pytest.mark.parametrize("gap,expected", [("", "10 5"), ("0", "0 0"), ("17", "17 8")])
def test_gap_values(sh, gap: str, expected: str):
    out = run(
        sh,
        f"POPUP_GAP_RAW={gap!r}\nPOPUP_MARGIN=10 POPUP_GAP=5\n_popup_apply_gap\n"
        'printf "%s %s" "$POPUP_MARGIN" "$POPUP_GAP"',
    )
    assert out == expected, out


def test_theme_width_reads_direct_window_width(sh, box):
    """只认顶层 window 里的直接 px，忽略注释和嵌套选择器的 width。"""
    path = box.root / "test.rasi"
    path.write_text(
        "/* width: 999px; */\n"
        '@import "omakase-base"\n'
        "window {\n"
        "  /* width: 888px; */\n"
        "  width: 400px;\n"
        "}\n"
        "element-text { width: 38px; }\n"
    )
    out = sh(PRELUDE + f'_popup_theme_width "{path}"').assert_rc(0).out
    assert out == "400", out


def test_theme_width_accepts_single_line_window(sh, box):
    path = box.root / "test.rasi"
    path.write_text("window { width: 440px; }\n")
    out = sh(PRELUDE + f'_popup_theme_width "{path}"').assert_rc(0).out
    assert out == "440", out


@pytest.mark.parametrize(
    "text",
    [
        "window { width: calc(100% - 10px); }\n",
        "window { width: 0px; }\n",
        "window { width: 400; }\n",
        "window { }\n",
        "other { width: 400px; }\n",
    ],
)
def test_theme_width_rejects_computed_or_missing(sh, box, text: str):
    path = box.root / "bad.rasi"
    path.write_text(text)
    sh(PRELUDE + f'_popup_theme_width "{path}"').assert_rc(1)
