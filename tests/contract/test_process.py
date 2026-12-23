"""process：后台进程启停的匹配、幂等、settle 与自身排除。

用真实复制出来的 sleep 二进制当被管进程（名字唯一，避免碰到机器上别的东西）；
沙盒默认 stub 了 pgrep/sleep，这里换回真货。
"""

from __future__ import annotations

import os
import shutil
import subprocess
from pathlib import Path

from support.omakase import Sandbox

_SYS_PATH = "/usr/local/bin:/usr/bin:/bin"


def _which(name: str) -> str:
    found = shutil.which(name, path=_SYS_PATH)
    assert found, f"测试需要系统 {name}"
    return found


REAL_PGREP = _which("pgrep")
REAL_PKILL = _which("pkill")
REAL_SLEEP = _which("sleep")


def _real(box: Sandbox, name: str, path: str) -> None:
    stub = box.bin / name
    stub.unlink(missing_ok=True)
    stub.symlink_to(path)


def _pids(pattern: str, *, full: bool = False) -> list[str]:
    cmd = [REAL_PGREP, "-f" if full else "-x", "--", pattern]
    done = subprocess.run(cmd, capture_output=True, text=True)
    return done.stdout.split()


def _make_daemon(box: Sandbox, suffix: str) -> Path:
    # 进程名取唯一前缀（Linux comm 最长 15 字节），避免撞上宿主机已有进程
    exe = box.home / f"omtp{os.getpid() % 10000}{suffix}"
    shutil.copy2(REAL_SLEEP, exe)
    exe.chmod(0o755)
    return exe


def _cleanup(name: str) -> None:
    subprocess.run([REAL_PKILL, "-KILL", "-x", "--", name[:15]], capture_output=True)


def test_start_and_stop_exact_name_is_idempotent(run, box: Sandbox):
    _real(box, "pgrep", REAL_PGREP)
    _real(box, "sleep", REAL_SLEEP)
    exe = _make_daemon(box, "a")
    try:
        run("sys-process", "start", "--settle", "--", str(exe), "30").assert_rc(0)
        assert _pids(exe.name), "start 后进程不在运行"
        run("sys-process", "start", "--", str(exe), "30").assert_rc(0)
        assert len(_pids(exe.name)) == 1, "已在运行不该重复拉起"

        run("sys-process", "stop", "--", str(exe), "30").assert_rc(0)
        assert _pids(exe.name) == [], "stop 后进程仍在运行"
        run("sys-process", "stop", "--", str(exe), "30").assert_rc(0)
    finally:
        _cleanup(exe.name)


def test_match_uses_cmdline_and_excludes_self(run, box: Sandbox):
    _real(box, "pgrep", REAL_PGREP)
    _real(box, "sleep", REAL_SLEEP)
    exe = _make_daemon(box, "b")
    # 匹配串会同时出现在 omakase sys-process 自己的参数里，必须排除自身否则 start 会误判已在运行
    pattern = f"{exe.name} 30"
    try:
        run("sys-process", "start", "--match", pattern, "--", str(exe), "30").assert_rc(0)
        assert _pids(pattern, full=True), "按命令行正则匹配没找到启动的进程"
        run("sys-process", "stop", "--match", pattern, "--", str(exe), "30").assert_rc(0)
        assert _pids(pattern, full=True) == []
    finally:
        _cleanup(exe.name)


def test_stop_force_kills_process_ignoring_term(run, box: Sandbox):
    _real(box, "pgrep", REAL_PGREP)
    _real(box, "sleep", REAL_SLEEP)
    token = f"omtpign{os.getpid() % 10000}"
    try:
        r = run(
            "sys-process",
            "start",
            "--match",
            token,
            "--",
            "bash",
            "-c",
            'trap "" TERM; while :; do /usr/bin/sleep 0.2; done',
            token,
        ).assert_rc(0)
        assert r.err == ""
        assert _pids(token, full=True)
        run("sys-process", "stop", "--match", token, "--", "bash", token).assert_rc(0)
        assert _pids(token, full=True) == []
    finally:
        subprocess.run([REAL_PKILL, "-KILL", "-f", "--", token], capture_output=True)


def test_start_failure_and_usage_errors(run, box: Sandbox):
    r = run("sys-process", "start").assert_rc(1)
    assert "需要 --" in r.err, r
    r = run("sys-process", "start", "--", str(box.home / "no-such-cmd")).assert_rc(1)
    assert "启动 no-such-cmd 失败" in r.err, r
    run("sys-process", "bogus").assert_rc(1)


def test_invalid_regex_fails_fast(run, box: Sandbox):
    _real(box, "pgrep", REAL_PGREP)
    r = run("sys-process", "stop", "--match", "[", "--", "anything").assert_rc(1)
    assert "pgrep 失败" in r.err, r
    r = run("sys-process", "start", "--match", "[", "--", str(box.home / "no-such")).assert_rc(1)
    assert "pgrep 失败" in r.err, r


def test_long_process_name_exact_match(run, box: Sandbox):
    _real(box, "pgrep", REAL_PGREP)
    _real(box, "sleep", REAL_SLEEP)
    name = f"omtp{os.getpid() % 10000}longdaemon"
    assert len(name) > 15
    exe = box.home / name
    shutil.copy2(REAL_SLEEP, exe)
    exe.chmod(0o755)
    try:
        run("sys-process", "start", "--", str(exe), "30").assert_rc(0)
        assert _pids(name[:15], full=False), "超过 15 字节的进程名应能按 comm 截断匹配"
        run("sys-process", "stop", "--", str(exe), "30").assert_rc(0)
        assert _pids(name[:15], full=False) == []
    finally:
        _cleanup(name)
