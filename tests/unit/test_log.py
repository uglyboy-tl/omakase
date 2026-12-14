"""日志：写盘格式、按大小轮转、非交互输出的重定向。

没有 CLI 入口，纯内部行为，所以走 sh() 直接调 lib/log.sh。
"""

from __future__ import annotations

from support.omakase import Sandbox


def test_path_shape(sh):
    r = sh("import log\nlog.path app").assert_rc(0)
    assert r.out.strip().endswith("/omakase/logs/app.log"), r


def test_write_appends_with_date_prefix(sh, box: Sandbox):
    sh("import log\nlog.write app 第一行\nlog.write app 第二行").assert_rc(0)
    log = box.state / "omakase" / "logs" / "app.log"
    lines = log.read_text().splitlines()
    assert len(lines) == 2, lines
    today = __import__("datetime").date.today().isoformat()
    assert lines[0].startswith(today), lines[0]
    assert lines[1].endswith("第二行"), lines[1]


def test_trim_leaves_small_file_alone(sh, box: Sandbox):
    path = box.state / "omakase" / "logs" / "small.log"
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("x\n")
    sh(f'import log\nlog.trim "{path}"').assert_rc(0)
    assert path.read_text() == "x\n"


def test_trim_keeps_tail_and_drops_cut_line(sh, box: Sandbox):
    path = box.state / "omakase" / "logs" / "big.log"
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("".join(f"2026-01-01 00:00:00 填充行 filler {i}\n" for i in range(9000)))
    sh(f'import log\nlog.trim "{path}"').assert_rc(0)
    assert path.stat().st_size <= 131072, path.stat().st_size
    first = path.read_text().splitlines()[0]
    assert first.startswith("2026-01-01 00:00:00"), first
    assert not path.with_name("big.log.trim").exists(), "轮转不该留下临时文件"


def test_redirect_hijacks_pipe_output(sh, box: Sandbox):
    """管道里（systemd / 键位）的输出去日志，别写进已关闭的 fd。"""
    sh("import log core/console\nlog.redirect pipelog\necho 管道里的输出").assert_rc(0)
    log = box.state / "omakase" / "logs" / "pipelog.log"
    assert "管道里的输出" in log.read_text()


def test_redirect_keeps_explicit_redirect(sh, box: Sandbox):
    """调用方显式 `> file` 时不许抢：测的是 console.epipe.init 里那个 /dev/stdout 判断。"""
    out = box.home / "caller.txt"
    code = f'import log core/console\n( log.redirect keeplog; echo 给调用方 ) > "{out}"'
    sh(code).assert_rc(0)
    assert out.read_text().strip() == "给调用方"
    assert not (box.state / "omakase" / "logs" / "keeplog.log").exists()
