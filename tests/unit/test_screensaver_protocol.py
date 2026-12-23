"""lib/sys/screensaver.sh：屏保服务后端静态选择与解析。"""

from __future__ import annotations

from support.omakase import Sandbox

PRELUDE = "import sys/screensaver\n"


def _reply(code: str) -> str:
    return f"{PRELUDE}{code} && printf '%s' \"$REPLY\""


def test_screensaver_choices_and_resolve(sh, box: Sandbox):
    env = box.bare_env("xscreensaver-command", "dbus-send")
    r = sh(PRELUDE + "sys_screensaver_backend_choices", env=env).assert_rc(0)
    assert r.out_lines == [], r

    box.stub("xscreensaver-command")
    box.stub("dbus-send")
    r = sh(PRELUDE + "sys_screensaver_backend_choices", env=env).assert_rc(0)
    assert r.out_lines == ["xscreensaver", "dbus"], r
    r = sh(_reply("sys_screensaver_backend_resolve auto"), env=env).assert_rc(0)
    assert r.out == "xscreensaver", r
    r = sh(_reply("sys_screensaver_backend_resolve dbus"), env=env).assert_rc(0)
    assert r.out == "dbus", r
    r = sh(PRELUDE + "sys_screensaver_backend_resolve bogus", env=env)
    assert r.rc == 1 and "screensaver_backend 只能是" in r.err, r


def test_screensaver_doctor_reports_missing_commands(sh, box: Sandbox):
    env = box.bare_env("xscreensaver-command", "dbus-send")
    r = sh(PRELUDE + "sys_screensaver_backend_doctor", env=env).assert_rc(0)
    assert "check\tnote\t缺少屏保客户端命令" in r.out, r
