"""常驻进程的空闲开销：睡觉时不许频繁唤醒 / 起子进程。

`sys-session --watch` 空闲时只该每 5 秒探一次 X socket；屏保服务的 tick 在空闲时
不该碰任何外部命令（那条在 tests/unit/test_screensaver_idle.py）。这里用真实 sleep
+ 假 X socket 跑几秒 xtrace，预算写在 budgets.txt 的 idle 行。
"""

from __future__ import annotations

import os
import pathlib
import shutil
import socket
import sys
from pathlib import Path

import pytest

from support.omakase import Sandbox
from support.trace import trace_soak

pytestmark = pytest.mark.perf

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import budgets  # noqa: E402


def _fake_x_socket(display: str) -> socket.socket:
    """在 /tmp/.X11-unix 下造一个占位 socket（真实 X socket 也在那里）。"""
    directory = Path("/tmp/.X11-unix")
    if not directory.is_dir():
        pytest.skip("/tmp/.X11-unix 不存在（没有 X 会话）：空闲护栏需要真实 X socket 路径")
    path = directory / f"X{display.lstrip(':')}"
    try:
        sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        sock.bind(str(path))
    except OSError as exc:
        pytest.skip(f"无法创建假 X socket {path}：{exc}")
    return sock


def test_watch_idle_does_not_wake_or_fork_in_a_loop(box: Sandbox):
    """`sys-session --watch` 空闲观察窗：只允许 5 秒一次的 `_x_inode` 探活。"""
    idle = budgets.IDLE
    assert idle is not None
    pids, commands = idle.pids, idle.commands
    assert pids is not None and commands is not None

    display = f":{1000 + os.getpid() % 9000}"
    sock = _fake_x_socket(display)
    # shutil.which 会先看到沙盒 PATH 里的同名 stub，必须指到系统目录找真的 sleep
    real_sleep = shutil.which("sleep", path="/usr/local/bin:/usr/bin:/bin")
    assert real_sleep, "宿主机没有 sleep"
    # 沙盒默认把 sleep 换成立刻返回的 stub，这里必须用真的（否则循环空转）
    (box.bin / "sleep").write_text(f'#!/usr/bin/env bash\nexec {real_sleep} "$@"\n')
    (box.bin / "sleep").chmod(0o755)
    (box.bin / "xprop").write_text("#!/usr/bin/env bash\nprintf 'window id # 0xabc\\n'\n")
    (box.bin / "xprop").chmod(0o755)
    try:
        trace = trace_soak(
            box,
            list(idle.argv),
            seconds=budgets.IDLE_SECONDS,
            ready="_wait_rebuild",
            extra_env={"DISPLAY": display},
        )
    finally:
        sock.close()
        (Path("/tmp/.X11-unix") / f"X{display.lstrip(':')}").unlink(missing_ok=True)

    assert trace.timed_out, f"watch 在观察窗内自己退出了（rc={trace.result.rc}）：护栏没测到空闲"
    assert trace.commands > 0, "观察窗里没有任何命令：就绪标记 / 切窗口失效，预算断言没有意义"
    assert trace.commands <= commands, (
        f"空闲 {budgets.IDLE_SECONDS:g}s 执行了 {trace.commands} 条 bash 命令（上限 {commands}）："
        "`_wait_rebuild` 的轮询频率或子 shell 数变高了"
    )
    assert trace.bash_processes <= pids, (
        f"空闲 {budgets.IDLE_SECONDS:g}s 起了 {trace.bash_processes} 个 bash 进程（上限 {pids}）："
        "每轮多一层 $() / 子 shell 就会随轮询线性增长"
    )
