"""sys-session 会话初始化：日志与 --watch 的前置检查。"""

from __future__ import annotations

from support.omakase import Sandbox


def test_session_init_logs_wallpaper_skip_and_done(run, box: Sandbox):
    run("sys-session").assert_rc(0)
    log = (box.state / "omakase" / "logs" / "session.log").read_text()
    assert "壁纸：还没选过风格，跳过" in log, log
    assert "done" in log, log


def test_watch_without_xprop_exits_with_message(run, box: Sandbox):
    r = run("sys-session", "--watch", env=box.bare_env()).assert_rc(1)
    assert "需要 xprop" in r.err, r


def test_session_available_and_doctor(sh, box: Sandbox, script):
    missing = box.bare_env()
    r = sh(
        "import sys/session\nsys_session_available || { printf '%s' \"$SESSION_ERROR\"; exit 1; }",
        env=missing,
    )
    assert r.rc == 1 and r.out, r

    script("xprop", "exit 0\n")
    sh("import sys/session\nsys_session_available", env=missing).assert_rc(0)

    script("systemctl", "exit 0\n")
    script("loginctl", "printf 'yes\\n'\n")
    sh("import sys/session\nsys_session_available").assert_rc(0)

    script(
        "systemctl",
        """case "$*" in
  *ActiveState*) printf 'active\\n' ;;
  *Result*) printf 'success\\n' ;;
esac
""",
    )
    r = sh("import sys/session\nsys_session_doctor").assert_rc(0)
    assert "check\tok\tomakase-session.service 正在运行" in r.out, r
    assert "check\tok\tomakase-session-watch.service 正在运行" in r.out, r

    script("systemctl", "exit 1\n")
    r = sh("import sys/session\nsys_session_doctor").assert_rc(0)
    assert "check\tbad\tomakase-session.service（not-found）" in r.out, r


def test_x_socket_normalizes_display(sh):
    r = sh(
        'import sys/session\n_x_socket :0.0; printf "|"; _x_socket :1; printf "|"; _x_socket :2'
    ).assert_rc(0)
    assert r.out == "/tmp/.X11-unix/X0|/tmp/.X11-unix/X1|/tmp/.X11-unix/X2", r.out
