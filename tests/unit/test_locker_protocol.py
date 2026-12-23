"""lib/sys/locker.sh：锁屏后端选择、命令解析与 doctor 检查。"""

from __future__ import annotations

from support.omakase import Sandbox

PRELUDE = "import sys/locker\n"


def _reply(code: str) -> str:
    return f"{PRELUDE}{code} && printf '%s' \"$REPLY\""


def test_locker_resolve_choices_fallback_and_command(sh, box: Sandbox):
    env = box.bare_env("i3lock", "slock", "xsecurelock", "betterlockscreen")
    box.stub("slock")
    box.stub("betterlockscreen")

    r = sh(PRELUDE + "sys_locker_backend_choices", env=env).assert_rc(0)
    assert r.out_lines == ["slock", "betterlockscreen", "none"], r
    r = sh(_reply("sys_locker_backend_resolve auto"), env=env).assert_rc(0)
    assert r.out == "slock", r
    r = sh(_reply("sys_locker_backend_resolve i3lock"), env=env).assert_rc(0)
    assert r.out == "slock", r
    r = sh(_reply("sys_locker_backend_resolve none"), env=env).assert_rc(0)
    assert r.out == "none", r
    r = sh(PRELUDE + "sys_locker_backend_resolve @bad", env=env).assert_rc(1)
    assert "locker_backend 只能是" in r.err, r

    r = sh(_reply("sys_locker_backend_command slock"), env=env).assert_rc(0)
    assert r.out == "slock", r
    r = sh(_reply("sys_locker_backend_command betterlockscreen"), env=env).assert_rc(0)
    assert r.out == "betterlockscreen -l", r


def test_locker_falls_back_to_none_and_custom_command(sh, box: Sandbox):
    env = box.bare_env("i3lock", "slock", "xsecurelock", "betterlockscreen")
    r = sh(_reply("sys_locker_backend_resolve auto"), env=env).assert_rc(0)
    assert r.out == "none", r
    r = sh(_reply("sys_locker_backend_command auto"), env=env).assert_rc(0)
    assert r.out == "", r

    env["OMAKASE_LOCKER_CMD"] = "i3lock -n"
    r = sh(_reply("sys_locker_backend_resolve auto"), env=env).assert_rc(0)
    assert r.out == "custom", r
    r = sh(_reply("sys_locker_backend_command auto"), env=env).assert_rc(0)
    assert r.out == "i3lock -n", r
    r = sh(
        PRELUDE + "sys_locker_backend_command bogus || { printf '%s' \"$LOCKER_ERROR\"; exit 1; }",
        env=env,
    ).assert_rc(1)
    assert "未知的锁屏后端" in r.out, r


def test_locker_doctor_checks_reported(sh, box: Sandbox):
    env = box.bare_env("slock", "i3lock", "xsecurelock", "betterlockscreen")

    box.write_conf("locker_backend=bogus\n")
    r = sh(PRELUDE + "sys_locker_backend_doctor", env=env).assert_rc(0)
    assert "dep\t" not in r.out, r.out
    assert (
        "check\tbad\tlocker_backend 只能是 auto i3lock slock xsecurelock betterlockscreen none：bogus"
        in r.out
    ), r.out

    box.write_conf("locker_backend=none\nlock_idle_seconds=60\n")
    r = sh(PRELUDE + "sys_locker_backend_doctor", env=env).assert_rc(0)
    assert (
        "check\tnote\tlock_idle_seconds 已开但 locker_backend=none：到点只会出无认证遮罩" in r.out
    ), r.out

    box.write_conf("locker_backend=auto\nlock_idle_seconds=60\n")
    r = sh(PRELUDE + "sys_locker_backend_doctor", env=env).assert_rc(0)
    assert "check\tbad\tlocker_backend 无可用后端" not in r.out, r.out
    assert "check\tok\t锁屏后端 none" in r.out, r.out
    assert "check\tnote\tlock_idle_seconds 已开但无可用锁屏器：到点只会出无认证遮罩" in r.out, r.out


def test_locker_available_requires_own_screensaver_service(sh, box: Sandbox, script):
    env = box.bare_env("i3lock", "slock", "xsecurelock", "betterlockscreen")
    script("systemctl", "exit 3\n")
    sh(PRELUDE + "sys_locker_backend_available", env=env).assert_rc(1)
    script("systemctl", "exit 0\n")
    sh(PRELUDE + "sys_locker_backend_available", env=env).assert_rc(0)
