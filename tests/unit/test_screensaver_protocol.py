"""lib/sys/screensaver.sh：locker 后端协议与 doctor 行。"""

from __future__ import annotations

from support.omakase import Sandbox

PRELUDE = "import sys/screensaver\n"


def test_locker_resolve_choices_fallback_and_command(sh, box: Sandbox):
    env = box.bare_env("i3lock", "slock", "xsecurelock", "betterlockscreen")
    box.stub("slock")
    box.stub("betterlockscreen")

    r = sh(PRELUDE + "sys_screensaver_backend resolve --choices", env=env).assert_rc(0)
    assert r.out_lines == ["none", "slock", "betterlockscreen"], r
    r = sh(PRELUDE + "sys_screensaver_backend resolve auto", env=env).assert_rc(0)
    assert r.out.strip() == "slock", r
    r = sh(PRELUDE + "sys_screensaver_backend resolve i3lock", env=env).assert_rc(0)
    assert r.out.strip() == "slock", r
    r = sh(PRELUDE + "sys_screensaver_backend resolve none", env=env).assert_rc(0)
    assert r.out.strip() == "none", r
    r = sh(PRELUDE + "sys_screensaver_backend resolve @bad", env=env).assert_rc(1)
    assert "locker_backend 只能是" in r.err, r

    r = sh(PRELUDE + "sys_screensaver_backend locker-command slock", env=env).assert_rc(0)
    assert r.out == "slock", r
    r = sh(PRELUDE + "sys_screensaver_backend locker-command betterlockscreen", env=env).assert_rc(
        0
    )
    assert r.out == "betterlockscreen -l", r


def test_locker_custom_command_and_unavailable(sh, box: Sandbox):
    env = box.bare_env("i3lock", "slock", "xsecurelock", "betterlockscreen")
    r = sh(PRELUDE + "sys_screensaver_backend resolve auto", env=env).assert_rc(1)
    assert "无可用后端" in r.err, r
    r = sh(PRELUDE + "sys_screensaver_backend locker-command auto", env=env).assert_rc(0)
    assert r.out == "", r

    env["OMAKASE_LOCKER_CMD"] = "i3lock -n"
    r = sh(PRELUDE + "sys_screensaver_backend resolve auto", env=env).assert_rc(0)
    assert r.out.strip() == "custom", r
    r = sh(PRELUDE + "sys_screensaver_backend locker-command auto", env=env).assert_rc(0)
    assert r.out == "i3lock -n", r
    r = sh(PRELUDE + "sys_screensaver_backend locker-command bogus", env=env).assert_rc(1)
    assert "未知的锁屏后端" in r.err, r


def test_locker_doctor_checks_reported(sh, box: Sandbox):
    env = box.bare_env("slock", "i3lock", "xsecurelock", "betterlockscreen")

    box.write_conf("locker_backend=bogus\n")
    r = sh(PRELUDE + "sys_screensaver_backend doctor", env=env).assert_rc(0)
    assert "dep\tsys/screensaver\tbad\tlib:Xss\t" in r.out, r.out
    assert (
        "check\tbad\tlocker_backend 只能是 auto none i3lock slock xsecurelock betterlockscreen：bogus"
        in r.out
    ), r.out

    box.write_conf("locker_backend=none\nlock_idle_seconds=60\n")
    r = sh(PRELUDE + "sys_screensaver_backend doctor", env=env).assert_rc(0)
    assert (
        "check\tnote\tlock_idle_seconds 已开但 locker_backend=none：到点只会出无认证遮罩" in r.out
    ), r.out

    box.write_conf("locker_backend=auto\nlock_idle_seconds=60\n")
    r = sh(PRELUDE + "sys_screensaver_backend doctor", env=env).assert_rc(0)
    assert (
        "check\tbad\tlocker_backend 无可用后端：i3lock/slock/xsecurelock/betterlockscreen" in r.out
    ), r.out
    assert "check\tnote\tlock_idle_seconds 已开但无可用锁屏器：到点只会出无认证遮罩" in r.out, r.out
