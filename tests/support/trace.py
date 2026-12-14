"""用 bash 自带的 xtrace 量「执行重量」：bash 进程数、执行命令数、碰过哪些文件。

这些数字跟机器快慢无关（同码跑几遍完全一致），所以能卡得很紧；绝对耗时见 perf 的预算表。
"""

from __future__ import annotations

import re
import tempfile
from dataclasses import dataclass
from pathlib import Path

from support.omakase import REPO_ROOT, Result, Sandbox, run_cli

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
    return Trace(result=result, commands=commands, pids=frozenset(pids), files=frozenset(files))
