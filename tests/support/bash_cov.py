"""bash 的行覆盖率：把 xtrace 轨迹（`+@<绝对路径>:<行号>: <命令>`）汇总成表。

coverage 不认识 bash，只能靠 `BASH_ENV` 给每个子 bash 打开 xtrace（接线在 tests/support/product_cov.py）。
按约定排除 `lib/doctor/`、`bin/omakase-setup`（系统安装，人工过）、`lib/core/`（bashlet 上游已测）、`vendor/`。
"""

from __future__ import annotations

import collections
import os
import pathlib
import re
import sys

SKIP_PREFIX = ("lib/doctor/", "bin/omakase-setup", "lib/core/")
SCOPES = ("lib/", "themes/", "menu/", "plugins/", "bin/")
TRACE = re.compile(r"^\++@([^:]+):(\d+):")

# 让被测的每个 bash 进程都往同一个文件追加执行过的行。
# PS4 里的 BASH_SOURCE 在 `bash -c` 顶层未定义，必须有 :- 兜底。
BASH_ENV = """\
exec 9>>"{trace}"
export BASH_XTRACEFD=9
PS4='+@${{BASH_SOURCE:-?}}:${{LINENO}}: '
set -x
"""


def executable_lines(path: pathlib.Path) -> set[int]:
    """近似：非空且非注释就算可执行行（`case` 的 `)` 行也计入，分母略偏大）。"""
    return {
        i
        for i, line in enumerate(path.read_text(errors="replace").splitlines(), 1)
        if line.strip() and not line.strip().startswith("#")
    }


def report(trace: pathlib.Path) -> None:
    repo = pathlib.Path(__file__).resolve().parents[2]
    hit: dict[str, set[int]] = collections.defaultdict(set)
    for line in trace.read_text(errors="replace").splitlines():
        found = TRACE.match(line)
        if not found:
            continue
        # source 路径可能带 ../..（import 从 api/power 运行时的 _LIB_DIR 未规范化），先归一化再判断归属
        raw = os.path.normpath(found.group(1))
        repo_s = str(repo)
        if raw != repo_s and not raw.startswith(repo_s + os.sep):
            continue
        rel = str(pathlib.Path(raw).relative_to(repo))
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
    low = [row for row in sorted(rows, key=lambda row: row[2] / row[1]) if row[2] / row[1] < 0.4]
    if low:
        print("\n低于 40% 的文件（未覆盖行给前 3 段，补用例时直接定位）：")
        for rel, lines, got, lost in low:
            print(f"  {rel:38s} {got:4d}/{lines:4d} = {100 * got / lines:5.1f}%  {_ranges(lost)}")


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
    return "未覆盖 " + ", ".join(shown)


if __name__ == "__main__":
    # 手动看某次采集的轨迹：uv run python tests/support/bash_cov.py <trace>
    for arg in sys.argv[1:]:
        report(pathlib.Path(arg))
