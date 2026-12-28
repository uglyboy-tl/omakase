#!/usr/bin/env python3
"""ANSI 解析与 Pango 转换（rofi 查看器用）；--with-width 时先输出最大显示宽度行，供一次解析同时算字号。"""

import argparse
import os
import re
import sys
import unicodedata

DEFAULT_PALETTE = {
    0: "#313244",
    1: "#f38ba8",
    2: "#a6e3a1",
    3: "#f9e2af",
    4: "#89b4fa",
    5: "#cba6f7",
    6: "#94e2d5",
    7: "#cdd6f4",
    8: "#6c7086",
    9: "#f38ba8",
    10: "#a6e3a1",
    11: "#f9e2af",
    12: "#89b4fa",
    13: "#f5c2e7",
    14: "#94e2d5",
    15: "#f5e0dc",
}

CSI_RE = re.compile(r"\x1b\[([0-9;]*)([A-Za-z])")

COLOR_KEYS = {
    "black": 0,
    "red": 1,
    "green": 2,
    "yellow": 3,
    "blue": 4,
    "magenta": 5,
    "cyan": 6,
    "white": 7,
    "bright_black": 8,
    "bright_red": 9,
    "bright_green": 10,
    "bright_yellow": 11,
    "bright_blue": 12,
    "bright_magenta": 13,
    "bright_cyan": 14,
    "bright_white": 15,
}


def load_palette(path):
    """从 colors.toml 加载调色板（兼容 key = "#hex" 格式）"""
    palette = dict(DEFAULT_PALETTE)
    if not path or not os.path.isfile(path):
        return palette
    vals = {}
    try:
        with open(path, encoding="utf-8") as f:
            for line in f:
                line = line.strip()
                if "=" not in line or line.startswith("#") or line.startswith(";"):
                    continue
                k, v = line.split("=", 1)
                k = k.strip()
                v = v.strip().strip('"').strip("'")
                if v.startswith("#") and len(v) == 7:
                    vals[k] = v
    except OSError:
        return palette
    for name, idx in COLOR_KEYS.items():
        if name in vals:
            palette[idx] = vals[name]
    return palette


def max_cells_width(lines):
    return max((len(cells) for cells in lines), default=0)


def color_256(n):
    """256 色索引 → #hex（仅处理 cube + grayscale）"""
    if n < 16:
        return None
    if n < 232:
        n -= 16
        r, g, b = n // 36, (n // 6) % 6, n % 6

        def conv(x):
            return 0 if x == 0 else 55 + x * 40

        return f"#{conv(r):02x}{conv(g):02x}{conv(b):02x}"
    v = 8 + (n - 232) * 10
    return f"#{v:02x}{v:02x}{v:02x}"


def resolve_color(color, palette):
    """把解析出的颜色 token 解析成 #hex；None/主题槽位/256 色/真彩色。"""
    if color is None:
        return None
    if isinstance(color, str):
        return color
    if color < 16:
        return palette.get(color)
    return color_256(color)


def cell_width(c):
    return 2 if unicodedata.east_asian_width(c) in ("W", "F") else 1


def _parse_sgr(params, fg, bold):
    codes = [int(x) for x in params.split(";") if x != ""] or [0]
    k = 0
    while k < len(codes):
        cd = codes[k]
        if cd == 0:
            fg, bold = None, False
        elif cd == 1:
            bold = True
        elif cd == 22:
            bold = False
        elif cd == 39:
            fg = None
        elif 30 <= cd <= 37:
            idx = cd - 30
            fg = idx + 8 if bold else idx
        elif 90 <= cd <= 97:
            fg = cd - 90 + 8
        elif cd == 38 and k + 1 < len(codes) and codes[k + 1] == 5 and k + 2 < len(codes):
            fg = codes[k + 2]
            k += 2
        elif cd == 38 and k + 1 < len(codes) and codes[k + 1] == 2 and k + 4 < len(codes):
            fg = f"#{codes[k + 2]:02x}{codes[k + 3]:02x}{codes[k + 4]:02x}"
            k += 4
        k += 1
    return fg, bold


def parse_ansi_stream(data):
    """解析 ANSI 流，返回每行的 cells 列表；颜色保留为 token，由渲染器决定如何解析。

    只处理 SGR（颜色/粗体）；其它 CSI（含光标移动）直接忽略。
    CJK 字符占两个 cell：CJK 本身 + "\x00" 占位。
    """
    output_lines = []
    for raw in data.split("\n"):
        cells = []
        fg = None
        bold = False
        i = 0
        n = len(raw)

        while i < n:
            c = raw[i]
            if c == "\x1b" and i + 1 < n and raw[i + 1] == "[":
                m = CSI_RE.match(raw, i)
                if m:
                    params, final = m.group(1), m.group(2)
                    i = m.end()
                    if final == "m":
                        fg, bold = _parse_sgr(params, fg, bold)
                    continue

            cells.append((c, fg, bold))
            if cell_width(c) == 2:
                cells.append(("\x00", fg, bold))
            i += 1

        output_lines.append(cells)
    return output_lines


def strip_trailing_blank(cells):
    while cells and cells[-1][0] in (" ", "\x00"):
        cells.pop()


def iter_runs(cells, by_width=False):
    """把 cells 合并为连续 run，按 (fg, bold) 分组。

    by_width=True 时同时按显示宽度拆分（CJK/半角不混在同一 run）。
    """
    i, n = 0, len(cells)
    while i < n:
        ch, fg, bold = cells[i]
        if ch == "\x00":
            i += 1
            continue
        w = cell_width(ch) if by_width else None
        j = i + 1
        while j < n:
            cj, fj, bj = cells[j]
            if fj != fg or bj != bold or cj == "\x00":
                break
            if by_width and cell_width(cj) != w:
                break
            j += 1
        text = "".join(c[0] for c in cells[i:j] if c[0] != "\x00")
        yield text, fg, bold
        i = j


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
