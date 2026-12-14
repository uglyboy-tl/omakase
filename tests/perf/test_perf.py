"""性能护栏：结构指标（进程数 / 惰性加载）+ 与 `omakase -v` 的耗时比值。

结构指标能抓「多了一层进程」，但抓不住「一个 bash 行里多了外部 fork」（xtrace 里各占一行）；
耗时比值补这一段。取 min 而非均值，理由见 tests/README.md「性能护栏」。

跑法：`./tests/run perf`。预算不是目标值，是回归护栏：合理地增加层数时连同实测一起改。
"""

from __future__ import annotations

import time

import pytest

from support.omakase import Sandbox, run_cli
from support.trace import trace_run

pytestmark = pytest.mark.perf

# (argv, bash 进程上限, 执行命令数上限)，后者注释里是实测值
WEIGHT_BUDGET = [
    (("-v",), 2, 360),  # 现在 1 / 329
    (("--help",), 2, 590),  # 现在 1 / 534
    (("config", "ui_font_size"), 2, 465),  # 现在 1 / 423
    (("plugin", "list"), 3, 880),  # 现在 1 / 802
    (("ui-theme", "--list"), 4, 600),  # 现在 3 / 542
    (("ui-keys",), 3, 410),  # 现在 1 / 371
    (("volume", "get"), 3, 480),  # 现在 1 / 438
    (("ui-theme", "nord"), 24, 2500),  # 现在 19 / 2274（全量渲染：每个目标一次 sed，并行起）
]

# (argv, 相对 `omakase -v` 的倍数上限)，注释里是实测倍数
LATENCY_RATIO = [
    (("config", "ui_font_size"), 1.8),  # 现在 1.30
    (("ui-theme", "--list"), 2.6),  # 现在 2.06（换回 find|xargs 后 3.19，会红）
    (("plugin", "list"), 3.0),  # 现在 2.39
    (("ui-keys",), 5.6),  # 现在 4.60
    (("ui-theme", "nord"), 22),  # 现在 17.8（全量渲染 125ms；模板数量翻倍就会红）
]

ROUNDS = 12
MENU_ROUNDS = 5


@pytest.mark.parametrize("argv,max_pids,max_commands", WEIGHT_BUDGET)
def test_command_weight_stays_within_budget(
    box: Sandbox, argv: tuple[str, ...], max_pids: int, max_commands: int
):
    trace = trace_run(box, list(argv), extra_env={"DISPLAY": ":0"})
    assert trace.result.rc in (0, 1), trace.result
    assert trace.bash_processes <= max_pids, (
        f"{argv} 起了 {trace.bash_processes} 个 bash 进程（上限 {max_pids}）："
        f"多出来的一层通常是新加的 $() 或 omakase 子进程"
    )
    assert trace.commands <= max_commands, (
        f"{argv} 执行了 {trace.commands} 条 bash 命令（上限 {max_commands}）："
        f"注意外部 fork 不体现在这个数字上，那类回归由 min 耗时兜"
    )


def test_menu_page_process_budget(box: Sandbox):
    """打开一页菜单的串行进程数：每多一层 `omakase` 子进程就多约 19ms 手感延迟。"""
    box.stub("rofi", exit_code=1)
    trace = trace_run(box, ["menu", "theme"], extra_env={"DISPLAY": ":0"})
    assert trace.result.rc == 0, trace.result
    assert trace.bash_processes <= 30, f"菜单页起了 {trace.bash_processes} 个 bash 进程（现在 27）"


def test_entry_does_not_load_renderer_or_plugins(box: Sandbox):
    """入口只该加载 core/args：`-v` 与 `config` 碰渲染器或插件就是回归。"""
    for argv in (["-v"], ["config", "ui_font_size"]):
        trace = trace_run(box, argv)
        assert not trace.touched("themes/"), f"{argv} 加载了 themes/：{trace.sources()}"
        assert not trace.touched("plugins/"), f"{argv} 加载了 plugins/：{trace.sources()}"
        assert not trace.touched("lib/doctor"), f"{argv} 加载了 doctor：{trace.sources()}"


def test_alias_scan_only_for_unknown_words(box: Sandbox):
    """插件目录只在「首个参数不是内置子命令」时才扫（入口的省时优化）。"""
    plain = trace_run(box, ["-v"])
    assert not plain.touched("lib/plugin/alias"), plain.sources()

    alias = trace_run(box, ["no-such-command"])
    assert alias.result.rc != 0
    assert alias.touched("lib/plugin/alias"), alias.sources()


@pytest.fixture(scope="module")
def baseline_ms(tmp_path_factory: pytest.TempPathFactory) -> float:
    """`omakase -v` 的 min：只做后面比值的分母（小样本，7 次足够）。"""
    sandbox = Sandbox(tmp_path_factory.mktemp("baseline"))
    best = float("inf")
    for _ in range(7):
        started = time.perf_counter()
        run_cli(sandbox, ["-v"])
        best = min(best, (time.perf_counter() - started) * 1000)
    return best


def _measure(benchmark, box: Sandbox, argv: tuple[str, ...], rounds: int = ROUNDS) -> float:
    """用 pytest-benchmark 测一条命令的 min（毫秒）。"""
    benchmark.pedantic(
        run_cli,
        args=(box, list(argv)),
        kwargs={"extra_env": {"DISPLAY": ":0"}},
        rounds=rounds,
        iterations=1,
        warmup_rounds=2,
    )
    return benchmark.stats.stats.min * 1000


@pytest.mark.parametrize("argv,max_ratio", LATENCY_RATIO)
def test_latency_ratio_across_machines(
    benchmark, box: Sandbox, baseline_ms: float, argv: tuple[str, ...], max_ratio: float
):
    """与 `-v` 的比值：不依赖机器快慢，换机器也能跑。"""
    fastest = _measure(benchmark, box, argv)
    ratio = fastest / baseline_ms
    assert ratio <= max_ratio, (
        f"{argv} 是 `omakase -v` 的 {ratio:.2f}x（上限 {max_ratio}x，"
        f"{fastest:.1f}ms vs {baseline_ms:.1f}ms）：先看热路径里是不是多了外部 fork"
        f"（`find` / `basename` / `omakase` 各算一次）"
    )


def test_menu_open_latency(benchmark, box: Sandbox, baseline_ms: float):
    """菜单首屏：串了 bash + rofi，按与 `-v` 的比值卡（现在约 19x）。"""
    box.stub("rofi", exit_code=1)
    benchmark.pedantic(
        run_cli,
        args=(box, ["menu", "theme"]),
        kwargs={"extra_env": {"DISPLAY": ":0"}},
        rounds=MENU_ROUNDS,
        iterations=1,
        warmup_rounds=1,
    )
    fastest = benchmark.stats.stats.min * 1000
    ratio = fastest / baseline_ms
    assert ratio <= 26, f"菜单首屏是 `-v` 的 {ratio:.1f}x（{fastest:.0f}ms），上限 26x（现在 19x）"
