#!/usr/bin/env python3
"""ANSI → ANSI 转换器（fzf preview 用）

光标移动被替换为精确的空格填充，否则 fzf preview 里对齐布局会错乱。
"""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from ansi_parse import iter_runs, run_cli, strip_trailing_blank


def fg_to_ansi(hex_color):
    h = hex_color.lstrip("#")
    r, g, b = int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16)
    return f"\033[38;2;{r};{g};{b}m"


def color_to_ansi(color):
    if isinstance(color, str):
        return fg_to_ansi(color)
    if color < 8:
        return f"\033[{30 + color}m"
    if color < 16:
        return f"\033[{90 + color - 8}m"
    return f"\033[38;5;{color}m"


def render_line_ansi(cells):
    if not cells:
        return ""

    strip_trailing_blank(cells)
    if not cells:
        return ""

    out = []
    prev = (None, False)
    for text, color, bold in iter_runs(cells):
        if (color, bold) != prev:
            out.append("\033[0m")
            if bold:
                out.append("\033[1m")
            if color is not None:
                out.append(color_to_ansi(color))
            prev = (color, bold)
        out.append(text)
    out.append("\033[0m")
    return "".join(out)


if __name__ == "__main__":
    run_cli(render_line_ansi, "ANSI → ANSI 转换器")
