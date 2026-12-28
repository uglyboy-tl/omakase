"""黑盒测试的支撑层：沙盒、CLI 调用结果、stub、断言。用例约定见 tests/README.md。"""

from __future__ import annotations

import atexit
import os
import shlex
import shutil
import subprocess
import sys
import tempfile
from dataclasses import dataclass
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
CLI = REPO_ROOT / "bin" / "omakase"
LIB_DIR = REPO_ROOT / "lib"
UI_KEYS_PY = LIB_DIR / "ui_keys.py"
MENU_BACKENDS = REPO_ROOT / "menu" / "backends"
THEME_PY = REPO_ROOT / "themes"
PY_DIRS = (
    LIB_DIR,
    MENU_BACKENDS,
    MENU_BACKENDS / "fzf",
    MENU_BACKENDS / "rofi",
    THEME_PY,
)

# `bare_env()` 用的最小系统命令集：只有被测脚本真的需要的那几个。
# 不够就加 —— 目标是「没 stub 的外部命令一律不存在」，包括机器上装了真货的
# ddcutil / wpctl / maim / feh。
ESSENTIAL = (
    "bash",
    "sh",
    "env",
    "cat",
    "cp",
    "mv",
    "rm",
    "rmdir",
    "mkdir",
    "ln",
    "touch",
    "ls",
    "stat",
    "readlink",
    "realpath",
    "dirname",
    "basename",
    "mktemp",
    "date",
    "sleep",
    "grep",
    "sed",
    "awk",
    "sort",
    "uniq",
    "head",
    "tail",
    "cut",
    "tr",
    "wc",
    "find",
    "xargs",
    "flock",
    "id",
    "whoami",
    "chmod",
    "tee",
    "paste",
    "seq",
    "expr",
    "uname",
    "hostname",
    "python3",
    "tar",
    "gzip",
    "true",
    "false",
)

_sysbin: Path | None = None


def system_bin() -> Path:
    """一份只含最小系统命令的目录（会话内共享），用来把真实后端挡在 PATH 外。"""
    global _sysbin
    if _sysbin is None:
        directory = Path(tempfile.mkdtemp(prefix="omakase-sysbin-"))
        # 会话共用一个目录，测试进程退出时清掉（否则每跑一次留一堆软链）
        atexit.register(shutil.rmtree, directory, True)
        for name in ESSENTIAL:
            found = shutil.which(name, path="/usr/local/bin:/usr/bin:/bin")
            if found:
                (directory / name).symlink_to(found)
        _sysbin = directory
    return _sysbin


# 沙盒里默认打掉的「会真动手」的外部命令：测试忘了 stub 时宁可什么也不做，
# 也别去关真实桌面（bspc）、发真实通知（notify-send）。
# 需要验证「命令不存在」时自己 unlink 掉。
AUTOSTUB = (
    "systemctl",
    "loginctl",
    "bspc",
    "xset",
    "pkill",
    "xdotool",
    "xrandr",
    "feh",
    "magick",
    "convert",
    "notify-send",
    "dunstify",
    "pgrep",
    # 选择界面：忘了 stub 时不要弹出真的 rofi / 开一个 fzf
    "rofi",
    "fzf",
    "gsettings",
    "brightnessctl",
    "ddcutil",
    "xbacklight",
    "wpctl",
    "pactl",
    "amixer",
    "maim",
    "scrot",
    "gnome-screenshot",
    "xfce4-screenshooter",
    "grim",
    # 等待只为等真实硬件就绪（合成器重载、X 起来）：沙盒里立刻返回
    "sleep",
    # fontconfig：真 fc-cache 会重建用户字体缓存，真 fc-list 的输出因机器而异
    "fc-cache",
    "fc-list",
    "fc-match",
)


class Sandbox:
    """一套隔离的 XDG 根 + HOME + stub 目录。

    仓库目录永远只读：被测命令的产物全部落在这里，用例结束时 pytest 的 tmp_path 自动清掉。
    """

    def __init__(self, root: Path) -> None:
        self.root = root
        self.config = root / "config"
        self.data = root / "data"
        self.state = root / "state"
        self.cache = root / "cache"
        self.home = root / "home"
        self.bin = root / "bin"
        self.run = root / "run"
        self.calls = root / "calls.log"
        for d in (self.config, self.data, self.state, self.cache, self.home, self.bin, self.run):
            d.mkdir(parents=True, exist_ok=True)
        for name in AUTOSTUB:
            # pgrep 默认「没找到进程」：沙盒里既不跑 xscreensaver 也不跑 dunst
            self.stub(name, exit_code=1 if name == "pgrep" else 0)
        # 硬件命令默认用 /bin/sh 挡掉：不碰真实设备，也不把 bash stub 算进进程预算
        for name in ("bluetoothctl", "nmcli", "wpa_cli"):
            path = self.bin / name
            path.write_text("#!/bin/sh\nexit 1\n")
            path.chmod(0o755)
        # 插件脚本按名字调 `omakase`（真实安装是一条 ~/.local/bin 软链），沙盒里补上
        (self.bin / "omakase").symlink_to(CLI)
        # 覆盖率跑法下，产品代码里的 `python3` 要指到装了 coverage 的解释器，否则覆盖率永远是 0。
        # 用 wrapper 而不是软链：软链会被 python 解析成 /usr/bin/python3，venv 就丢了
        if os.environ.get("COVERAGE_PROCESS_START"):
            shim = self.bin / "python3"
            shim.write_text(f'#!/usr/bin/env bash\nexec {shlex.quote(sys.executable)} "$@"\n')
            shim.chmod(0o755)

    def env(self) -> dict[str, str]:
        """子进程环境。PATH 只留 stub 目录 + 系统目录，避免捡到调用者的自定义命令。"""
        return {
            "HOME": str(self.home),
            "XDG_CONFIG_HOME": str(self.config),
            "XDG_DATA_HOME": str(self.data),
            "XDG_STATE_HOME": str(self.state),
            "XDG_CACHE_HOME": str(self.cache),
            # 锁文件（flock）也需要隔离，否则同一个用例的并发实例会互相等
            "XDG_RUNTIME_DIR": str(self.run),
            "OMAKASE_HOME": str(REPO_ROOT),
            # 用户插件目录固定到沙盒空目录：性能/结构测试只看系统插件，不受真实用户插件影响
            "PLUGINS_USER_DIR": str(self.root / "plugins-user"),
            # 渲染但不重载真实桌面（bspc / fcitx5 / pkill 之类）
            "OMAKASE_DRY_RUN": "1",
            # 交互后端、分页器、彩色输出一律关掉，输出才可断言
            "PAGER": "cat",
            "SYSTEMD_PAGER": "cat",
            "NO_COLOR": "1",
            "TERM": "dumb",
            "LC_ALL": "C.UTF-8",
            "PATH": f"{self.bin}:/usr/local/bin:/usr/bin:/bin",
            # 覆盖率跑法下才有：子 bash 靠它读 BASH_ENV，打开 xtrace 记执行轨迹
            **({"BASH_ENV": os.environ["BASH_ENV"]} if os.environ.get("BASH_ENV") else {}),
            # 覆盖率跑法下才有：子进程覆盖率（sitecustomize + coverage）
            **{
                key: os.environ[key]
                for key in ("PYTHONPATH", "COVERAGE_PROCESS_START", "COVERAGE_FILE")
                if os.environ.get(key)
            },
        }

    def bare_env(self, *hide: str) -> dict[str, str]:
        """PATH 里只有沙盒 stub + 最小系统命令，再摘掉 hide 里的 autostub。

        验「后端没装」用这个：光 unlink autostub 不够，真实二进制还在 /usr/bin 里（这台机器
        上 ddcutil / wpctl / maim 都是真的），会悄悄接管整条降级链。

        注意：它会从 `self.bin` 里删掉这些 stub，**同一 box 后续调用不再有它们**；
        一个用例里先 bare_env 再普通 run 会拿到缺 stub 的 PATH。
        """
        for name in hide:
            (self.bin / name).unlink(missing_ok=True)
        return {"PATH": f"{self.bin}:{system_bin()}"}

    def stub(self, name: str, *, exit_code: int = 0, output: str = "") -> Path:
        """在沙盒 PATH 里放一个假命令，每次调用把自己的参数追加进 calls.log。"""
        path = self.bin / name
        lines = [
            "#!/usr/bin/env bash",
            f"printf '%s %s\\n' '{name}' \"$*\" >> {shlex.quote(str(self.calls))}",
        ]
        if output:
            lines.append(f"printf '%s\\n' {shlex.quote(output)}")
        lines.append(f"exit {exit_code}")
        path.write_text("\n".join(lines) + "\n")
        path.chmod(0o755)
        return path

    def called(self) -> list[str]:
        """stub 收到的调用序列，一行一次。"""
        if not self.calls.exists():
            return []
        return self.calls.read_text().splitlines()

    def files(self) -> set[str]:
        """沙盒里的全部文件（相对沙盒根），用于断言「没留下垃圾」或「产物在哪」。"""
        return {
            str(p.relative_to(self.root))
            for p in self.root.rglob("*")
            if p.is_file() and p != self.calls and self.bin not in p.parents
        }

    def write_conf(self, text: str) -> Path:
        """写沙盒里的 local.conf（用户配置覆盖的唯一入口）。返回文件路径。"""
        path = self.config / "omakase" / "local.conf"
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)
        return path

    def read(self, rel: str) -> str:
        return (self.root / rel).read_text()

    def log_files(self) -> dict[str, str]:
        """`$XDG_STATE_HOME/omakase/logs/` 下的日志，键是文件名。

        GUI 后端的菜单会把输出整体重定向进日志（menu/page.sh:page_ui_init），
        所以「用户看到的话」有时在日志里而不在 stderr。
        """
        logs = self.state / "omakase" / "logs"
        if not logs.is_dir():
            return {}
        return {
            p.name: p.read_text(errors="replace") for p in sorted(logs.iterdir()) if p.is_file()
        }

    def logs_text(self) -> str:
        return "\n".join(self.log_files().values())

    def plugin(self, pid: str, *, extra: str = "", impl: bool = True, where: str = "repo") -> Path:
        """在沙盒里造一个插件目录。where: repo（第一方）/ user（第三方）。"""
        root = self.root / f"plugins-{where}"
        directory = root / pid
        directory.mkdir(parents=True, exist_ok=True)
        lines = [f"id={pid}", f"name={pid}"]
        if extra:
            lines.append(extra.rstrip("\n"))
        (directory / "plugin.conf").write_text("\n".join(lines) + "\nbin=impl\n")
        if impl:
            impl_path = directory / "impl"
            impl_path.write_text("#!/usr/bin/env bash\nprintf '%s\\n' \"$*\"\n")
            impl_path.chmod(0o755)
        return directory


@dataclass(frozen=True)
class Result:
    """一次 CLI 调用。断言失败时 pytest 打印的就是 __str__。"""

    argv: list[str]
    rc: int
    out: str
    err: str
    env: dict[str, str]

    def assert_rc(self, expected: int) -> Result:
        assert self.rc == expected, f"退出码期望 {expected}\n{self}"
        return self

    def assert_out(self, *needles: str) -> Result:
        for needle in needles:
            assert needle in self.out, f"stdout 里没有 {needle!r}\n{self}"
        return self

    def assert_err(self, *needles: str) -> Result:
        for needle in needles:
            assert needle in self.err, f"stderr 里没有 {needle!r}\n{self}"
        return self

    def assert_no_crash(self) -> Result:
        """任何输出里都不许出现 Python/bash 的崩溃痕迹——那说明降级链断了。"""
        markers = ("Traceback (most recent call last)", "unbound variable", "command not found")
        for stream, text in (("stdout", self.out), ("stderr", self.err)):
            for marker in markers:
                assert marker not in text, f"{stream} 里出现崩溃痕迹 {marker!r}\n{self}"
        return self

    @property
    def out_lines(self) -> list[str]:
        return self.out.splitlines()

    @property
    def hint(self) -> str:
        """贴进终端就能手跑的那一行。"""
        keys = (
            "HOME",
            "XDG_CONFIG_HOME",
            "XDG_DATA_HOME",
            "XDG_STATE_HOME",
            "XDG_CACHE_HOME",
            "OMAKASE_DRY_RUN",
            "PATH",
        )
        pairs = " ".join(f"{k}={self.env[k]}" for k in keys if k in self.env)
        return f"{pairs} {' '.join(map(shlex.quote, self.argv))}"

    def __str__(self) -> str:
        return (
            f"$ {' '.join(map(shlex.quote, self.argv))}\n"
            f"rc={self.rc}\n"
            f"--- stdout ---\n{self.out}"
            f"--- stderr ---\n{self.err}"
            f"复现：{self.hint}\n"
        )


def run_cli(
    sandbox: Sandbox,
    argv: list[str],
    *,
    stdin: str = "",
    timeout: int = 20,
    extra_env: dict[str, str] | None = None,
) -> Result:
    return _run(sandbox, [str(CLI), *argv], stdin=stdin, timeout=timeout, extra_env=extra_env)


# 内部函数的测试统一走这个前奏：子 bash 里装好 import，随后直接写 lib/ 的函数名
_UNIT_PRELUDE = 'set -uo pipefail\nsource "$OMAKASE_HOME/lib/core/import.sh"\n'


def run_unit(
    sandbox: Sandbox,
    code: str,
    *,
    stdin: str = "",
    timeout: int = 20,
    extra_env: dict[str, str] | None = None,
) -> Result:
    """在子 bash 里跑 lib/ 的内部函数（`import config/engine` 后再用）。

    只在从 CLI 真的触达不到时才用：mock 到内部函数就是测实现。
    """
    return _run(
        sandbox,
        ["bash", "-c", _UNIT_PRELUDE + code],
        stdin=stdin,
        timeout=timeout,
        extra_env=extra_env,
    )


def run_py(
    sandbox: Sandbox,
    script: str,
    *argv: str,
    stdin: str = "",
    timeout: int = 20,
    extra_env: dict[str, str] | None = None,
) -> Result:
    """跑 lib 根目录、menu/backends（含后端子目录）、themes 下当命令用的脚本。"""
    path = next(
        (directory / script for directory in PY_DIRS if (directory / script).exists()), None
    )
    assert path is not None, f"找不到 Python 脚本：{script}（查过 {PY_DIRS}）"
    return _run(
        sandbox,
        [sys.executable, str(path), *argv],
        stdin=stdin,
        timeout=timeout,
        extra_env=extra_env,
    )


def _run(
    sandbox: Sandbox,
    argv: list[str],
    *,
    stdin: str,
    timeout: int,
    extra_env: dict[str, str] | None,
) -> Result:
    env = sandbox.env()
    if extra_env:
        env.update(extra_env)
    try:
        done = subprocess.run(
            argv,
            cwd=str(sandbox.home),
            env=env,
            input=stdin,
            text=True,
            capture_output=True,
            timeout=timeout,
        )
    except subprocess.TimeoutExpired as exc:
        raise AssertionError(
            f"超时（{timeout}s）：{' '.join(map(shlex.quote, argv))}\n"
            f"stdout: {exc.output!r}\nstderr: {exc.stderr!r}"
        ) from exc
    shown = argv[1:] if len(argv) > 1 and Path(argv[0]).name == "bash" else argv
    return Result(
        argv=list(shown),
        rc=done.returncode,
        out=done.stdout,
        err=done.stderr,
        env=env,
    )
