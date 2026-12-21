#!/usr/bin/env python3
"""打印 ANSI 文本的最大显示宽度（列），供查看器按内容宽度自适应字号。"""

import sys

from ansi_parse import DEFAULT_PALETTE, parse_ansi_stream


def max_line_width(data):
    return max((len(cells) for cells in parse_ansi_stream(data, DEFAULT_PALETTE)), default=0)


def main():
    data = sys.stdin.buffer.read().decode("utf-8", "replace")
    print(max_line_width(data))


if __name__ == "__main__":
    main()
