"""渲染引擎（themes/python/render_theme.py）的纯函数语义：调色板解析、派生色算式、替换与报错。

端到端（目标清单、备份、事务性）在 contract/test_theme.py；这里只锁算法与边界。
"""

from __future__ import annotations

import pytest

from support.omakase import Sandbox

NORD = """# 注释
mode = "dark"
background = "#2e3440"   # 0 background
foreground = "#d8dee9"
blue = "#81a1c1"
bright_black = "#4c566a"
selection_background = "#4c566a"
selection_foreground = "#d8dee9"
"""


@pytest.fixture
def engine(py_lib):
    import render_theme

    return render_theme


def test_parse_colors_strips_quotes_and_tails(engine):
    vals = engine.parse_colors(NORD)
    assert vals["background"] == "#2e3440", "行尾注释要被切掉"
    assert "mode" not in vals and "# 注释" not in vals, "非颜色行与注释行不进来"
    assert engine.parse_colors('a = "#2e3440cc"\n')["a"] == "#2e3440cc", "8 位色要保留 alpha"
    assert engine.parse_colors('x="#12"\ny=#zzzzzz\n') == {}
    assert engine.parse_colors("重复 = #111111\n重复 = #222222\n")["重复"] == "#222222"


def test_derive_math_and_priority(engine):
    vals = engine.parse_colors(NORD)
    engine.derive(vals)
    # scale 80: 46,52,64 → 37,42,51
    assert vals["dark_background"] == "#252a33"
    # mix foreground 58% + background 42%（+50 四舍五入）
    assert vals["dark_foreground"] == "#9197a2"
    assert vals["accent"] == "#81a1c1", "@ 规则引用已有键"
    assert vals["light_foreground"] == "#e4e8f0", "操作数可写 #ffffff"
    # colors.toml 已声明的同名键优先：派生不覆盖
    vals["muted"] = "#010203"
    engine.derive(vals)
    assert vals["muted"] == "#010203"


def test_derive_scale_clips_at_255(engine):
    vals = {"background": "#ffffff"}
    engine.derive(vals)
    assert vals["lighter_background"] == "#ffffff", ">255 要夹到 255"


def test_build_tokens_injects_and_falls_back_icon(engine):
    vals = engine.parse_colors(NORD)
    tokens = engine.build_tokens(vals, family="TestFont", size="14", icon="", radius="10")
    assert tokens[b"{{ ui_font_family }}"] == b"TestFont"
    assert tokens[b"{{ font_icon }}"] == b"TestFont", "没配 nerd_font 就退回界面字体"
    assert tokens[b"{{ corner_radius }}"] == b"10"
    assert tokens[b"{{ background_strip }}"] == b"2e3440"

    with pytest.raises(engine.RenderError, match="无法确定字体"):
        engine.build_tokens({"background": "#2e3440"}, family="", size="", icon="", radius="10")


def test_substitute_leaves_unknown_tokens_for_error(engine):
    tokens = {b"{{ a }}": b"X", b"{{ a_strip }}": b"X"}
    out = engine.substitute(b"a={{ a }} b={{ a_strip }} c={{ nope }}\n", tokens)
    assert out == b"a=X b=X c={{ nope }}\n"
    with pytest.raises(engine.RenderError, match=r"未定义的变量:\n  \{\{ nope \}\}"):
        engine._render_template("t.tpl", b"c={{ nope }}\n", tokens)


def test_engine_rejects_empty_colors_file(py, box: Sandbox):
    colors = box.home / "empty.toml"
    colors.write_text("# 没有任何颜色定义\n")
    tpl = box.home / "t.tpl"
    tpl.write_text("x\n")
    env = {"_RENDER_FONT_FAMILY": "F", "_RENDER_FONT_SIZE": "12", "_RENDER_CORNER_RADIUS": "10"}
    r = py("render_theme.py", str(colors), stdin=f"{tpl}\t{box.home / 'out'}\n", env=env)
    r.assert_rc(1).assert_err("没有找到颜色定义")


def test_engine_cli_all_or_nothing_and_backup(py, box: Sandbox):
    tpl_ok = box.home / "ok.tpl"
    tpl_bad = box.home / "bad.tpl"
    tpl_ok.write_text("bg={{ background }}\n")
    tpl_bad.write_text("x={{ no_such_var }}\n")
    colors = box.home / "colors.toml"
    colors.write_text(NORD)
    dest_ok = box.home / "out" / "ok.conf"
    dest_bad = box.home / "out" / "bad.conf"
    dest_ok.parent.mkdir(parents=True)
    dest_ok.write_text("用户自己的内容\n")

    pairs = f"{tpl_ok}\t{dest_ok}\n{tpl_bad}\t{dest_bad}\n"
    env = {"_RENDER_FONT_FAMILY": "F", "_RENDER_FONT_SIZE": "12", "_RENDER_CORNER_RADIUS": "10"}
    r = py("render_theme.py", str(colors), stdin=pairs, env=env)
    r.assert_rc(1).assert_err("未定义的变量")
    assert dest_ok.read_text() == "用户自己的内容\n", "整批失败时一个目标都不许动"
    assert not dest_bad.exists()

    # 去掉坏模板后正常渲染；外来文件先备份一次
    pairs = f"{tpl_ok}\t{dest_ok}\n"
    py("render_theme.py", str(colors), stdin=pairs, env=env).assert_rc(0).assert_err("已备份原文件")
    assert dest_ok.read_text() == "bg=#2e3440\n"
    assert (box.home / "out" / "ok.conf.omakase.bak").read_text() == "用户自己的内容\n"
    py("render_theme.py", str(colors), stdin=pairs, env=env).assert_rc(0)
    assert (box.home / "out" / "ok.conf.omakase.bak").read_text() == "用户自己的内容\n", (
        "备份只留一次"
    )
