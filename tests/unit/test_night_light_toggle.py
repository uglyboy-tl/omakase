"""night-light 开关：后端探测、进程启停委托与 gamma 复位。"""

from __future__ import annotations

PRELUDE = 'source "$OMAKASE_HOME/plugins/night-light/toggle"\n'


def install_stubs(box, *, start_rc: int = 0, stop_rc: int = 0) -> None:
    """造一个 redshift 后端与记录调用的 omakase sys-process 壳（进程控制由 sys-process 的 contract 测）。"""
    calls = box.calls
    scripts = {
        "redshift": f"""case "$1" in
  -x) printf 'redshift %s\\n' "$*" >> {calls} ;;
esac
""",
        "pgrep": "exit 1\n",
        "omakase": f"""printf 'omakase %s\\n' "$*" >> {calls}
case "$2" in
  start) exit {start_rc} ;;
  stop) exit {stop_rc} ;;
esac
""",
    }
    for name, body in scripts.items():
        path = box.bin / name
        # box.bin/omakase 默认是指向仓库 bin/omakase 的软链：先断开，别写穿到真文件
        if path.is_symlink():
            path.unlink()
        path.write_text("#!/usr/bin/env bash\n" + body)
        path.chmod(0o755)


def test_requires_lists_both_backends(sh, box):
    install_stubs(box)
    out = sh(
        PRELUDE + 'printf "%s" "$("$OMAKASE_HOME/plugins/night-light/toggle" requires)"'
    ).assert_rc(0)
    assert out.out == "redshift|gammastep", out


def test_start_delegates_to_process_start(sh, box):
    install_stubs(box)
    sh(PRELUDE + "_start").assert_rc(0)
    calls = [c for c in box.called() if c.startswith("omakase sys-process start")]
    assert len(calls) == 1 and calls[0].endswith("/redshift"), box.called()


def test_start_with_settle_waits_wm_and_passes_settle(sh, box):
    install_stubs(box)
    sh(PRELUDE + "_start settle").assert_rc(0)
    calls = [c for c in box.called() if c.startswith("omakase sys-process start --settle")]
    assert len(calls) == 1, box.called()


def test_start_failure_adds_config_hint(sh, box):
    install_stubs(box, start_rc=1)
    r = sh(PRELUDE + "_start")
    assert r.rc == 1, r
    assert "geoclue" in r.err and "redshift" in r.err, r


def test_start_is_idempotent_when_already_running(sh, box):
    install_stubs(box)
    (box.bin / "pgrep").write_text("#!/usr/bin/env bash\nexit 0\n")
    (box.bin / "pgrep").chmod(0o755)
    sh(PRELUDE + "_start").assert_rc(0)
    assert not any(c.startswith("omakase sys-process start") for c in box.called())


def test_stop_stops_both_backends_and_resets_gamma(sh, box):
    install_stubs(box)
    sh(PRELUDE + "_stop").assert_rc(0)
    calls = box.called()
    assert "omakase sys-process stop -- redshift" in calls, calls
    assert "omakase sys-process stop -- gammastep" in calls, calls
    assert "redshift -x" in calls, calls


def test_stop_with_settle_passes_flag(sh, box):
    install_stubs(box)
    sh(PRELUDE + "_stop settle").assert_rc(0)
    calls = box.called()
    assert "omakase sys-process stop --settle -- redshift" in calls, calls
    assert "omakase sys-process stop --settle -- gammastep" in calls, calls


def test_stop_propagates_failure(sh, box):
    install_stubs(box, stop_rc=1)
    r = sh(PRELUDE + "_stop")
    assert r.rc == 1, r


def test_stop_without_backend_is_noop(sh, box):
    install_stubs(box)
    (box.bin / "redshift").unlink()
    (box.bin / "gammastep").unlink(missing_ok=True)
    # 宿主装了真 redshift，要用 bare_env 把 /usr/bin 里的后端也挡掉
    sh(PRELUDE + "_stop", env=box.bare_env()).assert_rc(0)
    assert box.called() == []
