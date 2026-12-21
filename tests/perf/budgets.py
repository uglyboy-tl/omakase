"""读 `budgets.txt`：每行一个命令的性能基线。

预算的**实测值**只写在同目录的 `budgets.txt`（改数值不用动 Python）；这里是解析、采样参数，
以及「允许多少波动」这一条策略（`TOLERANCE`）——表里写真实数字，余量在代码里一处给。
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
# 常驻进程的空闲观察窗（秒）：里的 fork / 唤醒次数预算写在 budgets.txt 的 idle 行
IDLE_SECONDS = 7.0

# 表里的倍数是实测值，这里是允许的波动：沙盒 min 已经很稳（±5%），留出来的是跨机器
# 的差（不同的 bash/awk/rofi 实现）。想整体放宽或收紧只改这一个数，不要往表里加余量。
TOLERANCE = 1.4

# 噪声是固定毫秒（调度/机器负载），不是比例：8ms 的命令抖 4ms 就是 0.55x。
# 只靠比例余量会把接近地板的小命令卡得过紧（实测 `config` 1.1x 会偶发超 1.65x），
# 而大命令（十几 x）又放得够宽。所以再给一个与基线无关的绝对毫秒余量。
NOISE_MS = 3.0


@dataclass(frozen=True)
class Budget:
    argv: tuple[str, ...]
    pids: int | None
    commands: int | None
    ratio: float | None
    usage: str  # weight | ratio | both | menu | theme | same | fonts | plugin | idle
    note: str


USAGES = {"weight", "ratio", "both", "menu", "theme", "same", "fonts", "plugin", "process", "idle"}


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

# 后四种（menu/theme/fonts/plugin）的 argv 带占位或用例自建环境，由专用用例断言，
# 所以两张表都只收 weight/both、ratio/both，消费方不再过滤
WEIGHT = [b for b in BUDGETS if b.pids is not None and b.usage in ("weight", "both")]
RATIO = [b for b in BUDGETS if b.ratio is not None and b.usage in ("ratio", "both")]
MENU = next((b for b in BUDGETS if b.usage == "menu"), None)
THEME = next((b for b in BUDGETS if b.usage == "theme"), None)
SAME = next((b for b in BUDGETS if b.usage == "same"), None)
FONTS = next((b for b in BUDGETS if b.usage == "fonts"), None)
PLUGIN = next((b for b in BUDGETS if b.usage == "plugin"), None)
PROCESS = next((b for b in BUDGETS if b.usage == "process"), None)
IDLE = next((b for b in BUDGETS if b.usage == "idle"), None)
assert MENU is not None and MENU.ratio is not None, "budgets.txt 缺 menu 行（用法列写 menu）"
assert THEME is not None and THEME.ratio is not None, "budgets.txt 缺 theme 行（用法列写 theme）"
assert SAME is not None and None not in (SAME.pids, SAME.commands, SAME.ratio), (
    "budgets.txt 的 same 行要同时写出进程、命令数与倍数"
)
assert FONTS is not None and None not in (FONTS.pids, FONTS.commands, FONTS.ratio), (
    "budgets.txt 的 fonts 行要同时写出进程、命令数与倍数"
)
assert PLUGIN is not None and None not in (PLUGIN.pids, PLUGIN.commands, PLUGIN.ratio), (
    "budgets.txt 的 plugin 行要同时写出进程、命令数与倍数"
)
assert PROCESS is not None and None not in (PROCESS.pids, PROCESS.commands, PROCESS.ratio), (
    "budgets.txt 的 process 行要同时写出进程、命令数与倍数"
)
assert IDLE is not None and None not in (IDLE.pids, IDLE.commands), (
    "budgets.txt 的 idle 行要同时写出进程与命令数"
)
