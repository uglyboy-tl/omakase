"""读 `budgets.txt`：每行一个命令的性能基线。

数值只写在同目录的 `budgets.txt`（改预算不用动 Python），这里只负责解析与采样参数。
"""

from __future__ import annotations

import pathlib
from dataclasses import dataclass

BUDGETS_FILE = pathlib.Path(__file__).resolve().parent / "budgets.txt"

# 采样参数：固定轮数，不自动校准（见 tests/README.md「性能护栏」）
ROUNDS = 12
WARMUP = 2
MENU_ROUNDS = 5
THEME_ROUNDS = 6


@dataclass(frozen=True)
class Budget:
    argv: tuple[str, ...]
    pids: int | None
    commands: int | None
    ratio: float | None
    usage: str  # weight | ratio | both | menu | theme
    note: str


USAGES = {"weight", "ratio", "both", "menu", "theme"}


def load(path: pathlib.Path | None = None) -> list[Budget]:
    rows: list[Budget] = []
    for lineno, raw in enumerate((path or BUDGETS_FILE).read_text().splitlines(), 1):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        parts = [p.strip() for p in line.split("|")]
        if len(parts) != 6:
            raise ValueError(
                f"{BUDGETS_FILE.name}:{lineno} 需要 6 列（命令|进程|命令数|倍数|用法|说明）"
            )
        cmd, pids, commands, ratio, usage, note = parts
        if not cmd:
            raise ValueError(f"{BUDGETS_FILE.name}:{lineno} 命令为空")
        if usage not in USAGES:
            raise ValueError(
                f"{BUDGETS_FILE.name}:{lineno} 用法列只能是 {'/'.join(sorted(USAGES))}"
            )
        rows.append(
            Budget(
                argv=tuple(cmd.split()),
                pids=None if pids == "-" else int(pids),
                commands=None if commands == "-" else int(commands),
                ratio=None if ratio == "-" else float(ratio),
                usage=usage,
                note=note,
            )
        )
    return rows


BUDGETS = load()

WEIGHT = [b for b in BUDGETS if b.pids is not None]
RATIO = [b for b in BUDGETS if b.ratio is not None]
MENU = next((b for b in BUDGETS if b.usage == "menu"), None)
THEME = next((b for b in BUDGETS if b.usage == "theme"), None)
assert MENU is not None and MENU.ratio is not None, "budgets.txt 缺 menu 行（用法列写 menu）"
assert THEME is not None and THEME.ratio is not None, "budgets.txt 缺 theme 行（用法列写 theme）"
