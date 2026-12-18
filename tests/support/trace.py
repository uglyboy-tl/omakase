"""用 bash 自带的 xtrace 量「执行重量」：bash 进程数、执行命令数、碰过哪些文件。

这些数字跟机器快慢无关（同码跑几遍完全一致），所以能卡得很紧；绝对耗时见 perf 的预算表。
"""

from __future__ import annotations

import os
import re
import signal
import subprocess
import tempfile
import time
from dataclasses import dataclass
from pathlib import Path

from support.omakase import CLI, REPO_ROOT, Result, Sandbox, run_cli

# NOTE: PS4 里的 BASH_SOURCE 在 `bash -c` 顶层未定义，配合被测脚本的 set -u 会直接炸
_ENV = """exec 9>>{log}
export BASH_XTRACEFD=9
PS4='+@${{BASH_SOURCE:-?}}:${{LINENO}}:${{BASHPID}}: '
set -x
"""

_LINE = re.compile(r"^\+@(.+):(\d+):(\d+): ")


@dataclass(frozen=True)
class Trace:
    """一次调用留下的执行痕迹。"""

    result: Result
    commands: int
    pids: frozenset[str]
    files: frozenset[str]
    timed_out: bool = False

    @property
    def bash_processes(self) -> int:
        return len(self.pids)

    def touched(self, prefix: str) -> bool:
        return any(name.startswith(prefix) for name in self.files)

    def sources(self) -> list[str]:
        """碰过的仓库文件（相对仓库根，去重排序）。"""
        return sorted(self.files)


def trace_run(
    sandbox: Sandbox,
    argv: list[str],
    *,
    extra_env: dict[str, str] | None = None,
    timeout: int = 20,
) -> Trace:
    """跑一次 CLI 并收集 xtrace 轨迹（临时文件用完就删，不污染沙盒产物）。"""
    with tempfile.TemporaryDirectory(prefix="omakase-trace-") as tmp:
        log = Path(tmp) / "trace.log"
        helper = Path(tmp) / "env.sh"
        log.touch()
        helper.write_text(_ENV.format(log=log))
        env = {"BASH_ENV": str(helper), **(extra_env or {})}
        result = run_cli(sandbox, argv, timeout=timeout, extra_env=env)
        raw = log.read_text(errors="replace")
    return _collect(raw, result)


def trace_soak(
    sandbox: Sandbox,
    argv: list[str],
    *,
    seconds: float,
    settle: float = 1.0,
    ready: str | None = None,
    extra_env: dict[str, str] | None = None,
) -> Trace:
    """启动一个常驻 CLI，跳过启动阶段后测 seconds 秒的空闲期 xtrace。

    `ready` 是 xtrace 里的就绪标记（例如进入空闲循环的某个命令）：轮询到它才切窗口，
    避免慢机器上启动期 xtrace 漏进观测窗；找不到时退回等 `settle` 秒。超时终止按
    进程组杀，避免残留的 sleep 让等待卡住或漏进下一次测量。
    """
    with tempfile.TemporaryDirectory(prefix="omakase-trace-") as tmp:
        log = Path(tmp) / "trace.log"
        helper = Path(tmp) / "env.sh"
        log.touch()
        helper.write_text(_ENV.format(log=log))
        env = {**sandbox.env(), "BASH_ENV": str(helper), **(extra_env or {})}
        proc = subprocess.Popen(
            [str(CLI), *argv],
            cwd=str(sandbox.home),
            env=env,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
        started = time.monotonic()
        offset: int | None = None
        marker = ready.encode() if ready else None
        while marker is not None and time.monotonic() - started < settle:
            data = log.read_bytes()
            found = data.find(marker)
            if found != -1:
                line_end = data.find(b"\n", found)
                offset = len(data) if line_end == -1 else line_end + 1
                break
            if proc.poll() is not None:
                break
            time.sleep(0.05)
        if offset is None:
            remaining = settle - (time.monotonic() - started)
            if remaining > 0:
                time.sleep(remaining)
            offset = log.stat().st_size
        rc = None
        timed_out = False
        try:
            rc = proc.wait(timeout=seconds)
        except subprocess.TimeoutExpired:
            _kill_group(proc)
            rc = proc.returncode
            timed_out = True
        raw = log.read_bytes()[offset:].decode(errors="replace")
    result = Result(argv=argv, rc=rc if rc is not None else -1, out="", err="", env=env)
    return _collect(raw, result, timed_out=timed_out)


def _kill_group(proc: subprocess.Popen) -> None:
    for sig in (signal.SIGTERM, signal.SIGKILL):
        try:
            os.killpg(proc.pid, sig)
        except ProcessLookupError:
            return
        try:
            proc.wait(timeout=2)
            return
        except subprocess.TimeoutExpired:
            continue


def _collect(raw: str, result: Result, *, timed_out: bool = False) -> Trace:
    pids: set[str] = set()
    files: set[str] = set()
    commands = 0
    for line in raw.splitlines():
        found = _LINE.match(line)
        if not found:
            continue
        commands += 1
        pids.add(found.group(3))
        path = Path(found.group(1))
        if path.is_absolute() and str(path).startswith(str(REPO_ROOT)):
            files.add(str(path.relative_to(REPO_ROOT)))
    return Trace(
        result=result,
        commands=commands,
        pids=frozenset(pids),
        files=frozenset(files),
        timed_out=timed_out,
    )
