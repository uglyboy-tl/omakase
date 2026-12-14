#!/usr/bin/env python3
"""把 bash 的 xtrace 轨迹汇总成行覆盖表（入口是 tests/support/cov.sh）。

轨迹每行是 PS4 展开的结果：`+@<绝对路径>:<行号>: <命令>`。
只统计仓库内的 shell 文件，且按约定排除：

- `lib/doctor.sh` / `lib/doctor/`：待重构
- `bin/omakase-setup`：系统安装流程，靠 `--dry-run` 人工过
- `vendor/`：第三方
"""

from __future__ import annotations

import collections
import pathlib
import re
import sys

SKIP_PREFIX = ("lib/doctor.sh", "lib/doctor/", "bin/omakase-setup")
SCOPES = ("lib/", "themes/", "menu/", "plugins/", "bin/")
TRACE = re.compile(r"^\+@([^:]+):(\d+):")


def executable_lines(path: pathlib.Path) -> set[int]:
    """近似：非空且非注释就算可执行行（`case` 的 `)` 行也计入，分母略偏大）。"""
    return {
        i
        for i, line in enumerate(path.read_text(errors="replace").splitlines(), 1)
        if line.strip() and not line.strip().startswith("#")
    }


def main(argv: list[str]) -> int:
    if len(argv) != 1:
        print("用法: cov.py <trace 文件>", file=sys.stderr)
        return 1
    repo = pathlib.Path(__file__).resolve().parents[2]
    hit: dict[str, set[int]] = collections.defaultdict(set)
    with open(argv[0], errors="replace") as fh:
        for line in fh:
            found = TRACE.match(line)
            if not found or not found.group(1).startswith(str(repo)):
                continue
            rel = str(pathlib.Path(found.group(1)).relative_to(repo))
            hit[rel].add(int(found.group(2)))

    rows = []
    for path in repo.rglob("*"):
        if not path.is_file() or {".git", ".venv", "vendor", "node_modules"} & set(path.parts):
            continue
        rel = str(path.relative_to(repo))
        if not rel.startswith(SCOPES) or path.suffix not in ("", ".sh"):
            continue
        if rel.startswith(SKIP_PREFIX):
            continue
        lines = executable_lines(path)
        if not lines:
            continue
        rows.append(
            (rel, len(lines), len(hit.get(rel, set()) & lines), lines - hit.get(rel, set()))
        )

    for scope in SCOPES:
        group = [row for row in rows if row[0].startswith(scope)]
        total = sum(row[1] for row in group)
        if not total:
            continue
        covered = sum(row[2] for row in group)
        print(f"{scope:11s} {covered:5d}/{total:5d} = {100 * covered / total:5.1f}%")

    total = sum(row[1] for row in rows)
    covered = sum(row[2] for row in rows)
    if total:
        print(f"{'合计':11s} {covered:5d}/{total:5d} = {100 * covered / total:5.1f}%")
    print("\n低于 40% 的文件（未覆盖行给前 3 段，补用例时直接定位）：")
    for rel, lines, got, lost in sorted(rows, key=lambda row: row[2] / row[1]):
        if got / lines < 0.4:
            print(f"  {rel:38s} {got:4d}/{lines:4d} = {100 * got / lines:5.1f}%  {_ranges(lost)}")
    return 0


def _ranges(numbers: set[int], limit: int = 3) -> str:
    """把未覆盖行号压成 `12-18, 42` 这种区段，最多 limit 段。"""
    spans: list[list[int]] = []
    for value in sorted(numbers):
        if spans and value == spans[-1][1] + 1:
            spans[-1][1] = value
        else:
            spans.append([value, value])
    shown = [f"{a}" if a == b else f"{a}-{b}" for a, b in spans[:limit]]
    if len(spans) > limit:
        shown.append("…")
    return "未覆盖 " + ", ".join(shown) if shown else ""


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
