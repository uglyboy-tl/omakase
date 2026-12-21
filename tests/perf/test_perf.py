"""性能护栏：结构指标（进程数 / 惰性加载）+ 与 `omakase -v` 的耗时比值。

结构指标能抓「多了一层进程」，但抓不住「一个 bash 行里多了外部 fork」（xtrace 里各占一行）；
耗时比值补这一段。取 min 而非均值，理由见 tests/README.md「性能护栏」。

跑法：`uv run pytest -m perf -n0`。预算在 `budgets.txt`（改数值只动那个文件），不是目标值而是回归护栏。
"""

from __future__ import annotations

import pathlib
import sys
import time

import pytest

from support.omakase import Sandbox, run_cli
from support.trace import trace_run

pytestmark = pytest.mark.perf

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import budgets  # noqa: E402


def _need(value, what: str):
    assert value is not None, f"budgets.txt 缺 {what}"
    return value


def _budget(value, name: str):
    return _need(value, name)


WEIGHT_CASES = [
    (b.argv, _need(b.pids, "weight pids"), _need(b.commands, "weight commands"))
    for b in budgets.WEIGHT
]
RATIO_CASES = [(b.argv, _need(b.ratio, "ratio")) for b in budgets.RATIO]


def seed_popup_theme(box: Sandbox) -> str:
    theme = box.config / "rofi" / "test.rasi"
    theme.parent.mkdir(parents=True, exist_ok=True)
    theme.write_text("window { width: 400px; }\n")
    return str(theme)


def seed_screenshot_backend(box: Sandbox, argv: tuple[str, ...]) -> None:
    """性能预算里的 screenshot 走外部工具 stub，避免真在桌面抓屏。"""
    if "screenshot" not in argv:
        return
    conf = box.config / "omakase" / "local.conf"
    conf.parent.mkdir(parents=True, exist_ok=True)
    text = conf.read_text() if conf.exists() else ""
    if "screenshot_backend=" not in text:
        conf.write_text(text + "screenshot_backend=maim\n")


@pytest.mark.parametrize("argv,max_pids,max_commands", WEIGHT_CASES)
def test_command_weight_stays_within_budget(
    box: Sandbox, argv: tuple[str, ...], max_pids: int, max_commands: int
):
    argv = tuple(seed_popup_theme(box) if part == "<theme>" else part for part in argv)
    seed_screenshot_backend(box, argv)
    trace = trace_run(box, list(argv), extra_env={"DISPLAY": ":0"})
    assert trace.result.rc in (0, 1, 2), trace.result  # 2 = 语义上的「无事可做」
    assert trace.bash_processes <= max_pids, (
        f"{argv} 起了 {trace.bash_processes} 个 bash 进程（上限 {max_pids}）："
        f"多出来的一层通常是新加的 $() 或 omakase 子进程"
    )
    assert trace.commands <= max_commands, (
        f"{argv} 执行了 {trace.commands} 条 bash 命令（上限 {max_commands}）："
        f"注意外部 fork 不体现在这个数字上，那类回归由 min 耗时兜"
    )


def _ratio_limit(ratio: float, baseline_ms: float) -> float:
    """实测倍数 × 比例容差，再加一笔绝对毫秒噪声（见 budgets.NOISE_MS）。"""
    return ratio * budgets.TOLERANCE + budgets.NOISE_MS / baseline_ms


def _limit_note(ratio: float, baseline_ms: float) -> str:
    """失败信息里把上限的来历写全：判定用的就是这个式子。"""
    return (
        f"实测预算 {ratio:g}x × 容差 {budgets.TOLERANCE:g} + "
        f"{budgets.NOISE_MS:g}ms/{baseline_ms:.1f}ms = {_ratio_limit(ratio, baseline_ms):.2f}x"
    )


def test_font_page_batches_thumbnails(benchmark, box: Sandbox, baseline_ms: float):
    """字体页的样张必须批量拿（`budgets.FONTS`）：退回逐行 worker 时进程与耗时都会线性长。

    用例自己播种字体与样张索引：默认沙盒的 fc-list 没有输出，那里量不出这个回归。
    """
    fonts = _budget(budgets.FONTS, "fonts")
    pids = _need(fonts.pids, "fonts pids")
    commands = _need(fonts.commands, "fonts commands")
    ratio_budget = _need(fonts.ratio, "fonts ratio")
    families = [f"Mono F{i}" for i in range(6)]
    pairs = "".join(f"{name}\t100\n" for name in families)
    names = "".join(f"{name}\n" for name in families)
    stub = box.bin / "fc-list"
    stub.write_text(
        '#!/usr/bin/env bash\ncase "$*" in\n'
        f"  *spacing*) printf '{pairs}' ;;\n"
        f"  *) printf '{names}' ;;\n"
        "esac\n"
    )
    stub.chmod(0o755)
    box.stub("rofi", exit_code=1)

    cache = box.cache / "omakase" / "font-preview"
    cache.mkdir(parents=True)
    index = []
    for i, name in enumerate(families):
        png = cache / f"seed{i}.png"
        png.write_bytes(b"x")
        index.append(f"{name}\t{png}")
    (cache / "index").write_text("\n".join(index) + "\n")

    trace = trace_run(box, list(fonts.argv), extra_env={"DISPLAY": ":0"})
    assert trace.result.rc == 0, trace.result
    assert trace.bash_processes <= pids, (
        f"菜单页起了 {trace.bash_processes} 个 bash 进程（上限 {pids}）："
        "样张退回逐行 worker 时会随字体数线性增长"
    )
    assert trace.commands <= commands, f"菜单页执行了 {trace.commands} 条命令（上限 {commands}）"

    fastest = _measure(benchmark, box, fonts.argv)
    ratio = fastest / baseline_ms
    limit = _ratio_limit(ratio_budget, baseline_ms)
    assert ratio <= limit, (
        f"字体页 min {fastest:.0f}ms = {ratio:.1f}x `-v`（{_limit_note(ratio_budget, baseline_ms)}）："
        "逐行 worker 会让每个字体各起一次完整进程"
    )


def test_plugin_run_baseline(benchmark, box: Sandbox, baseline_ms: float):
    """`plugin run` 自身的开销（`budgets.PLUGIN`）：插件什么都不做，多出来的全是它自己的壳。

    用例播种一个只 exit 0 的第三方插件：真插件里的逻辑会把预算盖住，量不到这一段。
    """
    plugin = _budget(budgets.PLUGIN, "plugin")
    pids = _need(plugin.pids, "plugin pids")
    commands = _need(plugin.commands, "plugin commands")
    ratio_budget = _need(plugin.ratio, "plugin ratio")
    directory = box.plugin("noop", where="user")
    impl = directory / "impl"
    impl.write_text("#!/usr/bin/env bash\nexit 0\n")
    impl.chmod(0o755)
    env = {
        "DISPLAY": ":0",
        "PLUGINS_USER_DIR": str(box.root / "plugins-user"),
        "PLUGINS_REPO_DIR": str(box.root / "plugins-repo"),
    }
    assert run_cli(box, ["plugin", "enable", "noop"], extra_env=env).assert_rc(0)

    assert "<noop>" in plugin.argv, "plugin 行的 argv 里要有 <noop> 占位（用例自己播种）"
    argv = ["noop" if part == "<noop>" else part for part in plugin.argv]
    trace = trace_run(box, argv, extra_env=env)
    assert trace.result.rc == 0, trace.result
    assert trace.bash_processes <= pids, (
        f"`plugin run` 起了 {trace.bash_processes} 个 bash 进程（上限 {pids}）："
        "它应当直接 exec，多一层 $( ) 或子 shell 就是回归"
    )
    assert trace.commands <= commands, (
        f"`plugin run` 执行了 {trace.commands} 条命令（上限 {commands}）："
        "入口不该拉配置/渲染/path 那些重东西"
    )
    fastest = _measure(benchmark, box, tuple(argv), env)
    ratio = fastest / baseline_ms
    limit = _ratio_limit(ratio_budget, baseline_ms)
    assert ratio <= limit, (
        f"`plugin run` min {fastest:.0f}ms = {ratio:.1f}x `-v`"
        f"（{_limit_note(ratio_budget, baseline_ms)}）"
    )


def test_process_start_baseline(benchmark, box: Sandbox, baseline_ms: float):
    """`process start` 的裸启动路径（`budgets.PROCESS`）：pgrep/sleep 用固定 stub，避免真实进程与等待。"""
    proc = _budget(budgets.PROCESS, "process")
    pids = _need(proc.pids, "process pids")
    commands = _need(proc.commands, "process commands")
    ratio_budget = _need(proc.ratio, "process ratio")
    assert "<noop>" in proc.argv, "process 行的 argv 里要有 <noop> 占位（用例替换成 /bin/true）"
    argv = tuple("/bin/true" if part == "<noop>" else part for part in proc.argv)

    state = box.root / "process-pgrep.state"
    pgrep = box.bin / "pgrep"
    pgrep.write_text(
        "#!/bin/sh\n"
        'if [ -e "$OMAKASE_PERF_STATE" ]; then\n'
        '  printf "12345\\n"\n'
        "  exit 0\n"
        "fi\n"
        ': > "$OMAKASE_PERF_STATE"\n'
        "exit 1\n"
    )
    pgrep.chmod(0o755)
    sleep_stub = box.bin / "sleep"
    sleep_stub.write_text("#!/bin/sh\nexit 0\n")
    sleep_stub.chmod(0o755)
    env = {"DISPLAY": ":0", "OMAKASE_PERF_STATE": str(state)}

    state.unlink(missing_ok=True)
    trace = trace_run(box, list(argv), extra_env=env)
    assert trace.result.rc == 0, trace.result
    assert state.exists(), "process start 没有进入启动后的探测路径"
    assert trace.bash_processes <= pids, (
        f"process start 起了 {trace.bash_processes} 个 bash 进程（上限 {pids}）"
    )
    assert trace.commands <= commands, (
        f"process start 执行了 {trace.commands} 条命令（上限 {commands}）"
    )

    def start_once():
        state.unlink(missing_ok=True)
        return run_cli(box, list(argv), extra_env=env)

    benchmark.pedantic(
        start_once,
        rounds=budgets.ROUNDS,
        iterations=1,
        warmup_rounds=budgets.WARMUP,
    )
    fastest = benchmark.stats.stats.min * 1000
    ratio = fastest / baseline_ms
    limit = _ratio_limit(ratio_budget, baseline_ms)
    assert ratio <= limit, (
        f"process start min {fastest:.0f}ms = {ratio:.1f}x `-v`"
        f"（{_limit_note(ratio_budget, baseline_ms)}）"
    )


def test_menu_page_weight(box: Sandbox):
    """菜单页的进程数 / 命令数（`budgets.MENU`）：图标 worker 每个候选行一条，掉进串行就会翻倍。"""
    menu = _budget(budgets.MENU, "menu")
    pids = _need(menu.pids, "menu pids")
    commands = _need(menu.commands, "menu commands")
    box.stub("rofi", exit_code=1)
    trace = trace_run(box, list(menu.argv), extra_env={"DISPLAY": ":0"})
    assert trace.result.rc == 0, trace.result
    assert trace.bash_processes <= pids, (
        f"菜单页起了 {trace.bash_processes} 个 bash 进程（上限 {pids}）"
    )
    assert trace.commands <= commands, f"菜单页执行了 {trace.commands} 条命令（上限 {commands}）"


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


def _measure(
    benchmark, box: Sandbox, argv: tuple[str, ...], env: dict[str, str] | None = None
) -> float:
    """用 pytest-benchmark 测一条命令的 min（毫秒）。"""
    benchmark.pedantic(
        run_cli,
        args=(box, list(argv)),
        kwargs={"extra_env": {"DISPLAY": ":0"} if env is None else env},
        rounds=budgets.ROUNDS,
        iterations=1,
        warmup_rounds=budgets.WARMUP,
    )
    return benchmark.stats.stats.min * 1000


@pytest.mark.parametrize("argv,max_ratio", RATIO_CASES)
def test_latency_ratio_across_machines(
    benchmark, box: Sandbox, baseline_ms: float, argv: tuple[str, ...], max_ratio: float
):
    """与 `-v` 的比值：不依赖机器快慢，换机器也能跑。"""
    seed_screenshot_backend(box, argv)
    fastest = _measure(benchmark, box, argv)
    ratio = fastest / baseline_ms
    limit = _ratio_limit(max_ratio, baseline_ms)
    assert ratio <= limit, (
        f"{argv} 是 `omakase -v` 的 {ratio:.2f}x"
        f"（{_limit_note(max_ratio, baseline_ms)}，{fastest:.1f}ms vs {baseline_ms:.1f}ms）："
        f"先看热路径里是不是多了外部 fork"
        f"（`find` / `basename` / `omakase` 各算一次）"
    )


def test_theme_render_latency(benchmark, box: Sandbox, baseline_ms: float):
    """换主题要真渲染：两套主题交替，别让「同主题短路」把测量变成空转（约 8x `-v`）。"""
    theme = _budget(budgets.THEME, "theme")
    pids = _need(theme.pids, "theme pids")
    commands = _need(theme.commands, "theme commands")
    ratio_budget = _need(theme.ratio, "theme ratio")
    trace = trace_run(box, ["ui-theme", "dracula"], extra_env={"DISPLAY": ":0"})
    assert trace.result.rc == 0, trace.result
    assert trace.bash_processes <= pids, (
        f"全量渲染起了 {trace.bash_processes} 个 bash 进程（上限 {pids}）："
        "渲染是单进程引擎一次调用，多出来的层会让渲染串行化"
    )
    assert trace.commands <= commands, f"全量渲染执行了 {trace.commands} 条命令（上限 {commands}）"
    themes = ("nord", "dracula")
    turn = {"i": 0}

    def apply_next():
        turn["i"] ^= 1
        return run_cli(box, ["ui-theme", themes[turn["i"]]], extra_env={"DISPLAY": ":0"})

    benchmark.pedantic(apply_next, rounds=budgets.THEME_ROUNDS, iterations=1, warmup_rounds=1)
    fastest = benchmark.stats.stats.min * 1000
    ratio = fastest / baseline_ms
    limit = _ratio_limit(ratio_budget, baseline_ms)
    assert ratio <= limit, (
        f"换主题 min {fastest:.0f}ms = {ratio:.1f}x `-v`（{_limit_note(ratio_budget, baseline_ms)}）"
    )


def test_theme_same_short_circuit(benchmark, box: Sandbox, baseline_ms: float):
    """同主题且输入未变：只算签名与检查产物，不重新渲染（约 6x `-v`）。"""
    same = _budget(budgets.SAME, "same")
    pids = _need(same.pids, "same pids")
    commands = _need(same.commands, "same commands")
    ratio_budget = _need(same.ratio, "same ratio")
    run_cli(box, ["ui-theme", "nord"], extra_env={"DISPLAY": ":0"})
    trace = trace_run(box, ["ui-theme", "nord"], extra_env={"DISPLAY": ":0"})
    assert trace.result.rc == 0, trace.result
    assert trace.bash_processes <= pids, (
        f"同主题短路起了 {trace.bash_processes} 个 bash 进程（上限 {pids}）"
    )
    assert trace.commands <= commands, (
        f"同主题短路执行了 {trace.commands} 条命令（上限 {commands}）"
    )
    fastest = _measure(benchmark, box, ("ui-theme", "nord"))
    ratio = fastest / baseline_ms
    limit = _ratio_limit(ratio_budget, baseline_ms)
    assert ratio <= limit, (
        f"同主题短路 min {fastest:.0f}ms = {ratio:.1f}x `-v`（{_limit_note(ratio_budget, baseline_ms)}）："
        "这条路不该走渲染引擎"
    )


def test_menu_open_latency(benchmark, box: Sandbox, baseline_ms: float):
    """菜单首屏：串了 bash + rofi，按与 `-v` 的比值卡（现在约 19x）。"""
    menu = _budget(budgets.MENU, "menu")
    ratio_budget = _need(menu.ratio, "menu ratio")
    box.stub("rofi", exit_code=1)
    benchmark.pedantic(
        run_cli,
        args=(box, ["menu", "theme"]),
        kwargs={"extra_env": {"DISPLAY": ":0"}},
        rounds=budgets.MENU_ROUNDS,
        iterations=1,
        warmup_rounds=1,
    )
    fastest = benchmark.stats.stats.min * 1000
    ratio = fastest / baseline_ms
    limit = _ratio_limit(ratio_budget, baseline_ms)
    assert ratio <= limit, (
        f"菜单首屏是 `-v` 的 {ratio:.1f}x（{fastest:.0f}ms），{_limit_note(ratio_budget, baseline_ms)}"
    )
