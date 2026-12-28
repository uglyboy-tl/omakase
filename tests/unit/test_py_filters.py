"""python 侧的纯逻辑：ANSI 解析/渲染、月历网格。

这些模块要么被 import（`ansi_to_pango`、`syshkd_shortcuts`），要么只在别处当脚本用，
所以直接 import 测函数，比喂 stdin 更能覆盖边界。
"""

from __future__ import annotations

import pytest


def test_cell_width_counts_cjk_as_two(py_lib):
    import ansi_to_pango

    assert ansi_to_pango.cell_width("a") == 1
    assert ansi_to_pango.cell_width("中") == 2
    assert ansi_to_pango.cell_width("Ａ") == 2  # 全角


@pytest.mark.parametrize(
    "index,expected",
    [
        (16, "#000000"),
        (196, "#ff0000"),
        (231, "#ffffff"),
        (232, "#080808"),
        (15, None),  # 0-15 交给调色板，不做 cube 计算
    ],
)
def test_color_256_cube_and_grayscale(py_lib, index: int, expected: str | None):
    import ansi_to_pango

    assert ansi_to_pango.color_256(index) == expected


def test_load_palette_reads_hex_values(py_lib, box):
    import ansi_to_pango

    palette_file = box.home / "colors.toml"
    palette_file.write_text('black = "#101010"\nwhite = "#eeeeee"\nname = "x"\n')
    palette = ansi_to_pango.load_palette(str(palette_file))
    assert palette[0] == "#101010"
    assert palette[7] == "#eeeeee"
    # 缺失的键保留内置默认值（每个都是 #rrggbb）
    assert palette[1].startswith("#") and len(palette[1]) == 7


def test_parse_ansi_stream_keeps_text_and_color(py_lib):
    import ansi_to_pango

    lines = ansi_to_pango.parse_ansi_stream("\x1b[31mred\x1b[0m plain")
    assert len(lines) == 1, "没有换行就只有一行"
    cells = lines[0]
    text = "".join(cell[0] for cell in cells)
    assert text == "red plain", repr(text)
    assert cells[0][1] == 1, "ANSI 31 保留为终端索引色 token"


def test_iter_runs_groups_same_style(py_lib):
    import ansi_to_pango

    cells = [("a", "#fff", 0), ("b", "#fff", 0), ("c", "#000", 0)]
    runs = list(ansi_to_pango.iter_runs(cells))
    assert [(text, color) for text, color, _bold in runs] == [("ab", "#fff"), ("c", "#000")]


def test_strip_trailing_blank(py_lib):
    import ansi_to_pango

    cells = [(" ", "#fff", 0), (" ", "#fff", 0)]
    cells.append(("x", "#fff", 0))
    ansi_to_pango.strip_trailing_blank(cells)
    assert cells[-1][0] == "x"


def test_pango_renderer_escapes_markup(py_lib):
    import ansi_to_pango

    assert ansi_to_pango.xml_escape("a<b&c") == "a&lt;b&amp;c"
    cells = ansi_to_pango.parse_ansi_stream("\x1b[31ma<b\x1b[0m")[0]
    out = ansi_to_pango.render_line_pango(cells)
    assert "&lt;" in out and "<span" in out, out


def test_pango_renderer_empty_line_is_nbsp(py_lib):
    import ansi_to_pango

    assert ansi_to_pango.render_line_pango([]) == "\u00a0"


# --- 月历 -----------------------------------------------------------------


def test_month_grid_layout(py_lib):
    import importlib.util
    from pathlib import Path

    path = Path(__file__).resolve().parents[2] / "plugins" / "calendar" / "calendar_view.py"
    spec = importlib.util.spec_from_file_location("calendar_view", path)
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)

    entries, rows, selected = module.month_grid(2026, 2)  # 2026-02 有 28 天，从周日开始
    assert rows == len(module.WEEKDAYS) and rows >= 7
    assert len(entries) == 7 * rows, (len(entries), rows)
    assert entries[0] == module.TOOLBAR[0], "第一格是工具条"
    assert module.OUT_MARK in entries, "月首尾的空位用占位符"
    assert selected is not None and selected > 0


def test_max_cells_width_uses_display_columns(py_lib):
    import ansi_to_pango

    lines = ansi_to_pango.parse_ansi_stream("中文\n12345\n")
    assert ansi_to_pango.max_cells_width(lines) == 5
    assert ansi_to_pango.max_cells_width([]) == 0


def test_ansi_parse_ignores_non_sgr_csi(py_lib):
    import ansi_to_pango

    cells = ansi_to_pango.parse_ansi_stream("abc\x1b[2DZ")[0]
    text = "".join(c for c, _, _ in cells if c != "\x00")
    assert text == "abcZ"
