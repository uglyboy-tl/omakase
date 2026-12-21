#!/usr/bin/env python3
"""ANSI → Pango 转换器（rofi 用）；--with-width 时先输出最大显示宽度行，供一次解析同时算字号。"""

import argparse
import sys

from ansi_parse import (
    cell_width,
    iter_runs,
    load_palette,
    max_cells_width,
    parse_ansi_stream,
    strip_trailing_blank,
)

LETTER_SPACING = 900  # Pango 单位，1024=1pt


def xml_escape(t):
    return t.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


def render_line_pango(cells, spacing=LETTER_SPACING):
    if not cells:
        return "\u00a0"

    strip_trailing_blank(cells)
    if not cells:
        return "\u00a0"

    out = []
    for text, fg, bold in iter_runs(cells, by_width=True):
        w = cell_width(text[0])
        attrs = [f'letter_spacing="{spacing * w}"']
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
    lines = parse_ansi_stream(data, load_palette(args.colors))
    out = sys.stdout
    if args.with_width:
        out.write(f"{max_cells_width(lines)}\n")
    for cells in lines:
        out.write(render_line_pango(cells) + "\n")


if __name__ == "__main__":
    main()
