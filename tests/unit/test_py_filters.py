"""python 侧的纯逻辑：ANSI 解析/渲染、图片缓存、月历网格。

这些模块要么被 import（`ansi_parse`、`syshkd_shortcuts`），要么只在别处当脚本用，
所以直接 import 测函数，比喂 stdin 更能覆盖边界。
"""

from __future__ import annotations

import base64
import os

import pytest

PNG_1X1 = base64.b64decode(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFAAH/q842iQAAAABJRU5ErkJggg=="
)


def test_cell_width_counts_cjk_as_two(py_lib):
    import ansi_parse

    assert ansi_parse.cell_width("a") == 1
    assert ansi_parse.cell_width("中") == 2
    assert ansi_parse.cell_width("Ａ") == 2  # 全角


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
    import ansi_parse

    assert ansi_parse.color_256(index) == expected


def test_load_palette_reads_hex_values(py_lib, box):
    import ansi_parse

    palette_file = box.home / "colors.toml"
    palette_file.write_text('black = "#101010"\nwhite = "#eeeeee"\nname = "x"\n')
    palette = ansi_parse.load_palette(str(palette_file))
    assert palette[0] == "#101010"
    assert palette[7] == "#eeeeee"
    # 缺失的键保留内置默认值（每个都是 #rrggbb）
    assert palette[1].startswith("#") and len(palette[1]) == 7


def test_parse_ansi_stream_keeps_text_and_color(py_lib):
    import ansi_parse

    palette = dict(ansi_parse.DEFAULT_PALETTE)
    lines = ansi_parse.parse_ansi_stream("\x1b[31mred\x1b[0m plain", palette)
    assert len(lines) == 1, "没有换行就只有一行"
    cells = lines[0]
    text = "".join(cell[0] for cell in cells)
    assert text == "red plain", repr(text)
    assert cells[0][1] == palette[1], "第一个字符要有颜色"


def test_iter_runs_groups_same_style(py_lib):
    import ansi_parse

    cells = [("a", "#fff", 0), ("b", "#fff", 0), ("c", "#000", 0)]
    runs = list(ansi_parse.iter_runs(cells))
    assert [(text, color) for text, color, _bold in runs] == [("ab", "#fff"), ("c", "#000")]


def test_strip_trailing_blank(py_lib):
    import ansi_parse

    cells = [(" ", "#fff", 0), (" ", "#fff", 0)]
    cells.append(("x", "#fff", 0))
    ansi_parse.strip_trailing_blank(cells)
    assert cells[-1][0] == "x"


def test_pango_renderer_escapes_markup(py_lib):
    import ansi_to_pango

    import ansi_parse

    assert ansi_to_pango.xml_escape("a<b&c") == "a&lt;b&amp;c"
    cells = ansi_parse.parse_ansi_stream("\x1b[31ma<b\x1b[0m", dict(ansi_parse.DEFAULT_PALETTE))[0]
    out = ansi_to_pango.render_line_pango(cells)
    assert "&lt;" in out and "<span" in out, out


def test_pango_renderer_empty_line_is_nbsp(py_lib):
    import ansi_to_pango

    assert ansi_to_pango.render_line_pango([]) == "\u00a0"


def test_ansi_renderer_roundtrip(py_lib):
    import ansi_to_ansi

    import ansi_parse

    assert ansi_to_ansi.fg_to_ansi("#ff0000").startswith("\x1b[")
    cells = ansi_parse.parse_ansi_stream("\x1b[31mred\x1b[0m", dict(ansi_parse.DEFAULT_PALETTE))[0]
    out = ansi_to_ansi.render_line_ansi(cells)
    assert "red" in out and "\x1b[" in out, repr(out)


# --- 图片缓存 -------------------------------------------------------------


@pytest.fixture
def cache(py_lib, box, monkeypatch):
    import image_cache

    monkeypatch.setattr(image_cache, "CACHE_DIR", box.cache / "image-cache")
    image_cache.CACHE_DIR.mkdir(parents=True, exist_ok=True)
    return image_cache


def test_cache_path_is_stable_and_content_sensitive(cache, box):
    src = box.home / "a.png"
    src.write_bytes(PNG_1X1)
    first = cache.cache_path(str(src))
    assert cache.cache_path(str(src)) == first
    os.utime(src, (1, 1))
    assert cache.cache_path(str(src)) != first, "mtime 变了就该换缓存键"


def test_cache_path_varies_with_size_limit(cache, box):
    src = box.home / "a.png"
    src.write_bytes(PNG_1X1)
    assert cache.cache_path(str(src), 100, 100) != cache.cache_path(str(src), 50, 50)


def test_parse_png_size_reads_ihdr(cache):
    assert cache._parse_png_size(PNG_1X1) == (1, 1)


def test_parse_png_size_rejects_non_png(cache):
    with pytest.raises(ValueError):
        cache._parse_png_size(b"not a png at all, really not")


def test_get_png_bytes_writes_cache(cache, box):
    src = box.home / "a.png"
    src.write_bytes(PNG_1X1)
    data = cache.get_png_bytes(str(src))
    assert data == PNG_1X1
    assert cache.cache_path(str(src)).exists()


def test_get_image_path_returns_cached_file(cache, box):
    src = box.home / "a.png"
    src.write_bytes(PNG_1X1)
    path = cache.get_image_path(str(src))
    assert path == str(cache.cache_path(str(src)))
    with open(path, "rb") as fh:
        assert fh.read() == PNG_1X1


def test_prune_removes_only_old_entries(cache, box):
    fresh = cache.CACHE_DIR / "fresh.png"
    stale = cache.CACHE_DIR / "stale.png"
    fresh.write_bytes(PNG_1X1)
    stale.write_bytes(PNG_1X1)
    os.utime(stale, (1, 1))
    cache.prune(max_age_days=1)
    assert fresh.exists() and not stale.exists()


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


def test_ansi_width_uses_display_columns_and_cursor_moves(py_lib):
    import ansi_width

    assert ansi_width.max_line_width("中文\n12345\n") == 5
    # 光标回退会覆盖旧内容，最大宽度按最终单元格列数算
    assert ansi_width.max_line_width("abc\x1b[2DZ\n") == 3
    assert ansi_width.max_line_width("") == 0


def test_ansi_width_handles_multi_param_cursor_safely(py_lib):
    import ansi_parse

    cells = ansi_parse.parse_ansi_stream("a\x1b[1;2Cb", ansi_parse.DEFAULT_PALETTE)[0]
    text = "".join(c for c, _, _ in cells if c != "\x00")
    assert text.startswith("a") and "b" in text
