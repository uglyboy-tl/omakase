#!/usr/bin/env python3
"""ANSI → Pango 转换器（rofi 用）；--with-width 时先输出最大显示宽度行，供一次解析同时算字号。"""

import argparse
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from ansi_parse import (
    DEFAULT_PALETTE,
    cell_width,
    iter_runs,
    load_palette,
    max_cells_width,
    parse_ansi_stream,
    resolve_color,
    strip_trailing_blank,
)

LETTER_SPACING = 900  # Pango 单位，1024=1pt


def xml_escape(t):
    return t.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


def render_line_pango(cells, spacing=LETTER_SPACING, palette=None):
    if not cells:
        return "\u00a0"

    strip_trailing_blank(cells)
    if not cells:
        return "\u00a0"

    palette = palette or DEFAULT_PALETTE
    out = []
    for text, color, bold in iter_runs(cells, by_width=True):
        w = cell_width(text[0])
        attrs = [f'letter_spacing="{spacing * w}"']
        fg = resolve_color(color, palette) if color is not None else None
        if fg:
            attrs.append(f'foreground="{fg}"')
        if bold:
            attrs.append('weight="bold"')
        body = xml_escape(text.replace(" ", "\u00a0"))
        out.append("<span " + " ".join(attrs) + ">" + body + "</span>")
    return "".join(out)


def main():
    ap = argparse.ArgumentParser(description="ANSI → Pango 转换器（rofi 用）")
    ap.add_argument("--colors", help="colors.toml 路径（主题调色板）")
    ap.add_argument("--with-width", action="store_true", help="先输出一行最大显示宽度")
    args = ap.parse_args()

    data = sys.stdin.buffer.read().decode("utf-8", "replace")
    lines = parse_ansi_stream(data)
    palette = load_palette(args.colors)
    out = sys.stdout
    if args.with_width:
        out.write(f"{max_cells_width(lines)}\n")
    for cells in lines:
        out.write(render_line_pango(cells, palette=palette) + "\n")


if __name__ == "__main__":
    main()
