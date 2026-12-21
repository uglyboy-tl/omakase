"""python 小工具：sxhkd 花括号展开、TSV 宽度对齐。

`ui_keys.py` 现在一个文件管三种模式：raw（doctor/单测）、`--rows`、`--align`；
纯函数（`expand` / `iter_entries`）直接 import 测，命令行行为另外验一遍。
"""

from __future__ import annotations

import pytest

from support.omakase import Sandbox

SXHKDRC = """# 注释不算键位
super + Return
\talacritty

XF86Audio{RaiseVolume,LowerVolume,Mute}
\tomakase volume {up,down,mute}

super + {1-3}
\tbspc desktop -f {1-3}
"""


@pytest.fixture
def sxhkdrc(box: Sandbox) -> str:
    path = box.home / "sxhkdrc"
    path.write_text(SXHKDRC)
    return str(path)


def test_expands_braces_line_by_line(py, sxhkdrc):
    r = py("ui_keys.py", sxhkdrc).assert_rc(0)
    rows = [line.split("\t", 1)[1] for line in r.out_lines]
    assert len(rows) == 7, r.out  # 1 条普通 + 3 条音量 + 3 条桌面
    assert "XF86AudioRaiseVolume\tomakase volume up" in rows
    assert "super + 3\tbspc desktop -f 3" in rows
    assert not any("# 注释" in row for row in rows)


def test_expand_is_importable_and_aligned(py_lib):
    """组数一致时按键位顺序对齐；这是 expand 的核心约定，直接调函数。"""
    import ui_keys as sx

    pairs = list(sx.expand("super + {1,2}", "foo {a,b}"))
    assert pairs == [("super + 1", "foo a"), ("super + 2", "foo b")]


@pytest.mark.parametrize(
    "key,cmd,expected",
    [
        # 键组多：行数跟键组走，命令组按序回绕
        (
            "super + {1,2,3}",
            "foo {a,b}",
            ["super + 1\tfoo a", "super + 2\tfoo b", "super + 3\tfoo a"],
        ),
        # 命令组多：只取前几个
        ("alt + {4,5}", "bar {x,y,z}", ["alt + 4\tbar x", "alt + 5\tbar y"]),
    ],
)
def test_lopsided_brace_groups_wrap(py, box: Sandbox, key: str, cmd: str, expected: list[str]):
    path = box.home / "lopsided.sxhkd"
    path.write_text(f"{key}\n\t{cmd}\n")
    r = py("ui_keys.py", str(path)).assert_rc(0).assert_no_crash()
    rows = [line.split("\t", 1)[1] for line in r.out_lines]
    assert rows == expected


def test_keys_rows_meta_protocol_dedupes_and_prettifies(py, box: Sandbox):
    conf = box.home / "keys.sxhkd"
    conf.write_text("super + {a,b}\n\tfoo {1,2}\nsuper + a\n\tdup\n")
    meta = f"F\t{conf}\t插件名\nF\t/missing/file\t别的\nL\tsuper + a\t框架标签\nD\tsuper\tSuper\n"
    r = py("ui_keys.py", "--rows", env={"_KEYS_META": meta})
    assert r.rc == 0, r
    assert r.out_lines == [
        "Super + a\t框架标签\tfoo 1",
        "Super + b\t插件名\tfoo 2",
    ]
    assert "ui_keys:" in r.err
    all_rows = py("ui_keys.py", "--rows", "--all", env={"_KEYS_META": meta}).out_lines
    assert len(all_rows) == 2, all_rows


def test_keys_rows_align_appends_hidden_command(py, box: Sandbox):
    conf = box.home / "keys.sxhkd"
    conf.write_text("super + {a,b}\n\tfoo {1,2}\n")
    meta = f"F\t{conf}\t插件名\nD\tsuper\tSuper\n"
    rows = py("ui_keys.py", "--rows", "--align", env={"_KEYS_META": meta}).out_lines
    assert len(rows) == 2, rows
    displays = [line.split("\x1f")[0] for line in rows]
    assert all("\t" not in display for display in displays), rows
    assert displays[0].startswith("Super + a") and "  foo 1" in displays[0], displays
    assert [line.split("\x1f")[-1] for line in rows] == ["foo 1", "foo 2"], rows


def test_keys_rows_align_keeps_tabs_inside_command(py, box: Sandbox):
    conf = box.home / "keys-tab.sxhkd"
    conf.write_text("super + t\n\tfoo\tbar\n")
    rows = py(
        "ui_keys.py", "--rows", "--align", env={"_KEYS_META": f"F\t{conf}\t插件名\n"}
    ).out_lines
    assert len(rows) == 1, rows
    display, cmd = rows[0].split("\x1f")
    assert cmd == "foo\tbar", rows
    assert "foo\tbar" in display, rows


def test_keys_rows_warns_on_malformed_meta(py, box: Sandbox):
    conf = box.home / "keys.sxhkd"
    conf.write_text("super + a\n\tfoo\n")
    meta = f"F\t{conf}\t插件名\nBROKEN\nF\t{conf}\ttoo\tmany\n"
    r = py("ui_keys.py", "--rows", env={"_KEYS_META": meta}).assert_rc(0)
    assert "元数据第 2 行格式错误" in r.err
    assert "元数据第 3 行格式错误" in r.err


def test_column_align_matches_display_width(py):
    rows = ["a\t中文\tx", "bbbb\tdddd\ty"]
    r = py("ui_keys.py", "--align", stdin="\n".join(rows) + "\n").assert_rc(0)
    lines = r.out_lines
    assert len(lines) == 2
    # 「a」补到 bbbb 的 4 列宽，「中文」按 2 列宽补到 4
    assert lines[0].startswith("a     中文  x"), lines
    assert lines[1].startswith("bbbb  dddd  y"), lines


def test_column_align_empty_input_is_ok(py):
    r = py("ui_keys.py", "--align", stdin="")
    r.assert_rc(0)
    assert r.out == ""
