#!/usr/bin/env python3
"""按显示宽度补齐 TSV 前两列，输出对齐后的文本（CJK 记 2 列）。"""

import sys
import unicodedata


def width(text):
    return sum(2 if unicodedata.east_asian_width(c) in ("W", "F") else 1 for c in text)


rows = [line.rstrip("\n").split("\t") for line in sys.stdin if line.strip()]
if not rows:
    raise SystemExit(0)

w0 = max(width(r[0]) for r in rows)
w1 = max(width(r[1]) for r in rows if len(r) > 1) if any(len(r) > 1 for r in rows) else 0

for r in rows:
    key = r[0]
    desc = r[1] if len(r) > 1 else ""
    tail = "\t".join(r[2:])
    line = key + " " * (w0 - width(key)) + "  " + desc + " " * (w1 - width(desc))
    print(f"{line}  {tail}" if tail else line)
