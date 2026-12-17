"""uxplay 开关：启停进程、幂等与失败报错。"""

from __future__ import annotations

from pathlib import Path

PRELUDE = 'source "$OMAKASE_HOME/plugins/uxplay/toggle"\n'


def install_stubs(box) -> Path:
    flag = box.root / "uxplay-running"
    calls = box.calls
    scripts = {
        "uxplay": f'printf "uxplay %s\\n" "$*" >> {calls}\ntouch {flag}\n',
        "pgrep": f"[ -f {flag} ] && exit 0 || exit 1\n",
        "pkill": f"rm -f {flag}\n",
    }
    for name, body in scripts.items():
        path = box.bin / name
        path.write_text("#!/usr/bin/env bash\n" + body)
        path.chmod(0o755)
    return flag


def test_requires_outputs_uxplay(sh, box):
    install_stubs(box)
    out = sh(PRELUDE + 'printf "%s" "$("$OMAKASE_HOME/plugins/uxplay/toggle" requires)"').assert_rc(
        0
    )
    assert out.out == "uxplay", out


def test_start_launches_uxplay_with_bt709(sh, box):
    install_stubs(box)
    sh(PRELUDE + "_start").assert_rc(0)
    assert "uxplay -bt709" in box.called(), box.called()


def test_start_is_idempotent_when_running(sh, box):
    flag = install_stubs(box)
    flag.write_text("run\n")
    sh(PRELUDE + "_start").assert_rc(0)
    assert not any(c.startswith("uxplay ") for c in box.called())


def test_stop_kills_running_uxplay(sh, box):
    flag = install_stubs(box)
    flag.write_text("run\n")
    sh(PRELUDE + "_stop").assert_rc(0)
    assert not flag.exists()


def test_stop_without_process_is_ok(sh, box):
    install_stubs(box)
    sh(PRELUDE + "_stop").assert_rc(0)


def test_stop_reports_failure_when_process_survives(sh, box):
    flag = install_stubs(box)
    flag.write_text("run\n")
    (box.bin / "pkill").write_text("#!/usr/bin/env bash\nexit 0\n")
    (box.bin / "pkill").chmod(0o755)
    r = sh(PRELUDE + "_stop")
    assert r.rc == 1, r
    assert "无法停止 uxplay" in r.err, r
