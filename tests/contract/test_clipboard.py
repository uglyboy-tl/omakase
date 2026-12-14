"""剪贴板：后端调用形状、stdin 与文件两种来源、缺后端时的失败语义。"""

from __future__ import annotations

import time

from support.omakase import Sandbox


def test_writes_stdin_with_configured_mime(run, box: Sandbox, stub):
    stub("xclip")
    run("clipboard", "-t", "text/plain", stdin="abc").assert_rc(0)
    assert box.called() == ["xclip -selection clipboard -t text/plain"], box.called()


def test_reads_file_argument(run, box: Sandbox, stub):
    stub("xclip")
    src = box.home / "shot.png"
    src.write_text("png")
    run("clipboard", "-t", "image/png", str(src)).assert_rc(0)
    assert "-selection clipboard -t image/png" in box.called()[0], box.called()


def test_unreadable_file_exits_1(run, box: Sandbox, stub):
    stub("xclip")
    stub("notify-send")
    r = run("clipboard", str(box.home / "nope"), env={"DISPLAY": ":0"}).assert_rc(1)
    assert "读不到文件" in r.err, r
    assert box.called() == [], "读不到文件时不该调后端"


def test_missing_backend_exits_1(sh):
    """没有后端时 clipboard_put 返回 1（cli 会把原因写成一条通知，这里只测裸函数）。"""
    r = sh('import api/clipboard/api\nPATH=/nonexistent clipboard_put text/plain ""')
    r.assert_rc(1)


def test_missing_type_value_is_usage_error(run):
    run("clipboard", "-t").assert_rc(1)


def test_xclip_output_does_not_hold_the_pipe(run, box: Sandbox):
    """xclip 会 fork 一个后台进程持有选区：stdout 没断开时调用方会一直等管道 EOF。"""
    (box.bin / "xclip").write_text("#!/usr/bin/env bash\n( sleep 5; echo late-stdout ) &\nexit 0\n")
    (box.bin / "xclip").chmod(0o755)
    started = time.monotonic()
    run("clipboard", stdin="abc", timeout=10).assert_rc(0)
    elapsed = time.monotonic() - started
    assert elapsed < 3, f"后台子进程继承了 stdout，调用方在等 EOF（{elapsed:.1f}s）"
