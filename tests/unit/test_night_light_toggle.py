"""night-light 开关：后端探测、启停调用与 gamma 复位。"""

from __future__ import annotations

from pathlib import Path

PRELUDE = 'source "$OMAKASE_HOME/plugins/night-light/toggle"\n'


def install_stubs(box) -> Path:
    flag = box.root / "redshift-running"
    calls = box.calls
    scripts = {
        "redshift": f"""case "$1" in
  -x) printf 'redshift %s\\n' "$*" >> {calls} ;;
  *) touch {flag} ;;
esac
""",
        "pgrep": f"[ -f {flag} ] && exit 0 || exit 1\n",
        "pkill": f"rm -f {flag}\n",
    }
    for name, body in scripts.items():
        path = box.bin / name
        path.write_text("#!/usr/bin/env bash\n" + body)
        path.chmod(0o755)
    return flag


def test_requires_lists_both_backends(sh, box):
    install_stubs(box)
    out = sh(
        PRELUDE + 'printf "%s" "$("$OMAKASE_HOME/plugins/night-light/toggle" requires)"'
    ).assert_rc(0)
    assert out.out == "redshift|gammastep", out


def test_start_launches_backend(sh, box):
    flag = install_stubs(box)
    sh(PRELUDE + "_start").assert_rc(0)
    assert flag.exists(), box.called()


def test_start_is_idempotent_when_already_running(sh, box):
    flag = install_stubs(box)
    flag.write_text("run\n")
    sh(PRELUDE + "_start").assert_rc(0)
    assert not any("redshift" in c for c in box.called())


def test_stop_kills_and_resets_gamma(sh, box):
    flag = install_stubs(box)
    flag.write_text("run\n")
    sh(PRELUDE + "_stop").assert_rc(0)
    assert not flag.exists()
    assert "redshift -x" in box.called(), box.called()


def test_stop_without_process_still_resets(sh, box):
    install_stubs(box)
    sh(PRELUDE + "_stop").assert_rc(0)
    assert "redshift -x" in box.called(), box.called()


def test_stop_reports_failure_when_process_cannot_be_killed(sh, box):
    flag = install_stubs(box)
    flag.write_text("run\n")
    # 假 pkill 什么都不做，进程永远「还在」
    (box.bin / "pkill").write_text("#!/usr/bin/env bash\nexit 0\n")
    (box.bin / "pkill").chmod(0o755)
    r = sh(PRELUDE + "_stop")
    assert r.rc == 1, r
    assert "无法停止 redshift" in r.err, r
