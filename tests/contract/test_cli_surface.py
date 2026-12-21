"""CLI 表面契约：子命令清单、帮助、版本、退出码约定。

这一层只断言用户看得见的东西。帮助文案的措辞随时会改，不是契约；
「有哪些子命令」「什么情况退几」才是。
"""

from __future__ import annotations

import re
import subprocess

import pytest

from support.omakase import REPO_ROOT, Sandbox

# 与 bin/omakase 的 _register_commands 对齐。新增子命令时这里必须同步，
# 否则 test_no_args_help_lists_all_subcommands 会红——这是有意的。
SUBCOMMANDS = [
    "menu",
    "ui-about",
    "plugin",
    "config",
    "backend",
    "notify",
    "screenshot",
    "volume",
    "brightness",
    "process",
    "power",
    "ui-theme",
    "ui-wallpaper",
    "ui-font",
    "ui-keys",
    "ui-polybar-popup",
    "doctor",
    "sys-session",
    "sys-sxhkd",
    "sys-wallpaper",
    "sys-screensaver",
]


def test_no_args_prints_help(run):
    r = run().assert_rc(0)
    r.assert_out("用法: omakase <子命令>")


def test_no_args_help_lists_all_subcommands(run):
    r = run().assert_rc(0)
    missing = [name for name in SUBCOMMANDS if name not in r.out]
    assert not missing, f"总帮助里缺子命令：{missing}（bin/omakase 新增后要同步 SUBCOMMANDS）"


@pytest.mark.parametrize("name", SUBCOMMANDS)
@pytest.mark.parametrize("flag", ["--help", "-h"])
def test_subcommand_help(run, name: str, flag: str):
    r = run(name, flag).assert_rc(0)
    r.assert_out(name).assert_no_crash()
    assert r.out.strip(), f"{name} {flag} 没有任何输出"
    assert r.err == "", f"{name} {flag} 不该往 stderr 写东西：{r.err!r}"


@pytest.mark.parametrize("name", SUBCOMMANDS)
def test_help_leaves_no_artifacts(run, box: Sandbox, name: str):
    """帮助路径不许有副作用：不建目录、不写缓存。"""
    run(name, "--help").assert_rc(0)
    assert box.files() == set(), f"{name} --help 在沙盒里留下了文件：{sorted(box.files())}"


@pytest.mark.parametrize("flag", ["-v", "--version"])
def test_version(run, repo, flag: str):
    version = re.search(r'^version = "([^"]+)"', (repo / "pyproject.toml").read_text(), re.M)
    assert version, "pyproject.toml 里找不到 version"
    expected = f"omakase {version.group(1)}"
    r = run(flag).assert_rc(0)
    assert r.out.strip() == expected, r


@pytest.mark.parametrize(
    "argv",
    [
        ("no-such-cmd",),
        ("--bogus",),
        ("ui-theme", "--bogus"),
        ("doctor", "--missing"),
        ("sys-sxhkd", "--bogus"),
    ],
)
def test_unknown_input_exits_1(run, argv: tuple[str, ...]):
    r = run(*argv).assert_rc(1)
    # 用法错误也要给出路：帮助必须仍然可见（stdout 或 stderr 之一）
    assert "用法" in r.out or "用法" in r.err, r


@pytest.mark.parametrize(
    "argv,needle",
    [
        (("volume", "bogus"), "未知动作"),
        (("screenshot", "bogus"), "未知模式"),
        (("brightness", "bogus"), "未知动作"),
        (("power", "bogus"), "不接受位置参数"),
        (("plugin", "bogus"), "不接受位置参数"),
        (("menu", "bogus"), "不接受位置参数"),
        (("ui-polybar-popup",), "需要 <theme.rasi>"),
        (("notify",), "缺少要发送的文本"),
        (("config",), "用法"),
        (("ui-theme", "no-such-theme"), ""),
        (("sys-wallpaper", "no-such-style"), ""),
        (("ui-wallpaper", "no-such-style"), ""),
        (("ui-font", "no-such-font"), ""),
    ],
)
def test_argument_misuse_exits_1(run, box: Sandbox, argv: tuple[str, ...], needle: str):
    r = run(*argv).assert_rc(1).assert_no_crash()
    if needle:
        # 原因可能在 stdout / stderr，也可能被 GUI 后端的日志重定向吞进 menu.log
        assert needle in r.err + r.out + box.logs_text(), r


def test_errors_go_to_stderr(run):
    """错误信息写 stderr、正常输出写 stdout——脚本调用方靠这个分流。"""
    r = run("volume", "bogus").assert_rc(1)
    assert r.err.strip(), r
    assert r.out.strip() == "", f"参数错误时 stdout 应为空：{r.out!r}"


def test_sys_session_nothing_to_do_still_succeeds(run, box: Sandbox):
    """还没选壁纸是正常状态：oneshot unit 里非 0 就是 failed，所以这里必须退 0。"""
    run("sys-session").assert_rc(0)
    assert "还没选过风格" in box.logs_text(), box.log_files()


# --x-ready 没有对应用例：它固定等 X 最多 10 秒（_wait_ready 10），在无 X 的沙盒里就是 10 秒空转，
# 而它唯一的契约「退出码始终 0」由代码里的 `return 0` 与 unit 的 TimeoutStartSec 兜住。


def test_menu_unknown_page_fails_before_ui(run, box: Sandbox):
    """未知页在开界面之前就被 args 挡掉（与 power / plugin 同一套子命令校验）。"""
    r = run("menu", "bogus", env={"SELECTOR_UI": "gui"}).assert_rc(1)
    assert "不接受位置参数" in r.err, r
    assert "子命令" in r.out and "theme" in r.out, "帮助里要列出可选页名"
    assert not [c for c in box.called() if c.startswith("rofi")], box.called()


def test_sandbox_is_clean_before_use(box: Sandbox):
    """地基自检：沙盒起手必须是空的，否则后面的「无产物」断言都是假的。"""
    assert box.files() == set()


def test_result_hint_is_runnable(run) -> None:
    """失败提示里那行命令必须真能跑（否则排查时它只是噪音）。"""
    r = run("-v")
    done = subprocess.run(r.hint, shell=True, cwd=str(REPO_ROOT), text=True, capture_output=True)
    assert done.returncode == 0, f"复现命令跑不通：{r.hint}\n{done.stderr}"
    assert done.stdout.strip() == r.out.strip()


def test_help_is_stable_across_runs(run) -> None:
    """帮助输出不该受调用次数/临时目录影响（排除路径拼错这类问题）。"""
    first = run("--help")
    second = run("--help")
    assert first.out == second.out, "两次 --help 输出不一致，可能有未排序的集合或时间戳"


def test_plugin_alias_fallback_does_not_crash(run):
    """未知子命令会先尝试插件 alias；没有命中时必须给出正常的用法错误，而不是崩。"""
    r = run("definitely-not-an-alias").assert_rc(1).assert_no_crash()
    assert r.err.strip() or r.out.strip(), r


@pytest.mark.parametrize("name", ["version", "ui-screensaver", "sys-screensaver-dbus", "clipboard"])
def test_removed_subcommands_stay_removed(run, name: str):
    """这些名字曾经是子命令：`-v` 才是版本，屏保归在 power / sys-screensaver 下，剪贴板直接调 xclip。"""
    run(name).assert_rc(1)


def test_entry_script_survives_empty_environment(cli, repo):
    """polybar 点击与 systemd unit 拉起时没有调用方环境，`set -u` 不能在这里炸。"""
    done = subprocess.run(
        [str(cli), "-v"],
        cwd=str(repo),
        env={"HOME": str(repo), "PATH": "/usr/local/bin:/usr/bin:/bin"},
        text=True,
        capture_output=True,
    )
    assert done.returncode == 0, done.stderr
    assert done.stdout.startswith("omakase "), done.stdout


def test_setup_is_self_contained():
    """安装器要能单独下载执行（curl … | bash）：不 source / import 仓库里的任何文件（含 lib/core）。"""
    text = (REPO_ROOT / "bin" / "omakase-setup").read_text()
    assert not re.search(r"^\s*(source|import|\.)\s", text, re.M), (
        "setup 不该 source/import 外部文件"
    )


def test_setup_help_works_when_piped(repo):
    """管道执行（没有 BASH_SOURCE 路径）时 --help 不依赖 $0 读到自己。"""
    script = (REPO_ROOT / "bin" / "omakase-setup").read_text()
    done = subprocess.run(
        ["bash", "-s", "--", "--help"],
        cwd=str(repo),
        input=script,
        text=True,
        capture_output=True,
    )
    assert done.returncode == 0, done.stderr
    assert "omakase-setup --dry-run" in done.stdout, done.stdout
