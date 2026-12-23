"""统一后端配置：可用后端列表、候选、校验写入与恢复默认(auto)。"""

from __future__ import annotations

from support.omakase import Sandbox


def test_backend_lists_components_and_current_values(run):
    r = run("sys-backend", "--list").assert_rc(0)
    rows = [line.split("\t") for line in r.out_lines]
    assert rows == [
        ["notify", "通知后端", "auto（当前：notify-send）"],
        ["volume", "音量后端", "auto（当前：wpctl）"],
        ["brightness", "亮度后端", "auto（当前：ddcutil）"],
        ["screenshot", "截图后端", "auto（当前：maim）"],
        ["wallpaper", "壁纸后端", "auto（当前：feh）"],
        ["screensaver", "屏保后端", "auto（当前：dbus）"],
        ["locker", "锁屏后端", "auto（当前：none）"],
    ], r


def test_backend_set_validates_available_choices_and_resets(run, box: Sandbox):
    run("sys-backend", "--set", "screenshot", "maim").assert_rc(0)
    assert run("config", "screenshot_backend").out.strip() == "maim"
    run("sys-backend", "--set", "screenshot", "auto").assert_rc(0)
    assert run("config", "screenshot_backend").out.strip() == "auto"


def test_backend_choices_reflect_availability(run, box: Sandbox):
    env = box.bare_env("maim", "pactl", "brightnessctl")
    r = run("sys-backend", "--list", "screenshot", env=env).assert_rc(0)
    assert "maim" not in r.out_lines
    assert "builtin" in r.out_lines
    r = run("sys-backend", "--list", "volume", env=env).assert_rc(0)
    assert r.out_lines == ["auto（当前：wpctl）", "wpctl", "amixer"], r
    r = run("sys-backend", "--list", "brightness", env=env).assert_rc(0)
    assert r.out_lines == ["auto（当前：ddcutil）", "ddcutil", "xbacklight"], r


def test_backend_rejects_invalid_and_unavailable_values(run, box: Sandbox):
    r = run("sys-backend", "--set", "volume", "bogus")
    assert r.rc == 1
    assert "volume_backend 只能是" in r.err, r
    env = box.bare_env("maim")
    r = run("sys-backend", "--set", "screenshot", "maim", env=env)
    assert r.rc == 1
    assert "maim" in r.err, r
    assert not (box.config / "omakase" / "local.conf").exists()


def test_backend_volume_brightness_set_and_reset(run, box: Sandbox):
    run("sys-backend", "--set", "volume", "pactl").assert_rc(0)
    assert run("config", "volume_backend").out.strip() == "pactl"
    run("sys-backend", "--set", "volume", "auto").assert_rc(0)
    assert run("config", "volume_backend").out.strip() == "auto"
    run("sys-backend", "--set", "brightness", "brightnessctl").assert_rc(0)
    assert run("config", "brightness_backend").out.strip() == "brightnessctl"
    run("sys-backend", "--set", "brightness", "auto").assert_rc(0)
    assert run("config", "brightness_backend").out.strip() == "auto"


def test_backend_auto_option_uses_current_auto_resolution(run, box: Sandbox):
    box.write_conf("screenshot_backend=builtin\n")
    r = run("sys-backend", "--list", "screenshot").assert_rc(0)
    assert r.out_lines[0] == "auto（当前：maim）", r


def test_backend_no_args_is_usage_error(run):
    r = run("sys-backend").assert_rc(1)
    assert "用法" in r.err, r


def test_backend_unknown_component_fails(run):
    r = run("sys-backend", "--list", "nope").assert_rc(1)
    assert "未知后端" in r.err, r


def test_old_api_choice_flags_are_removed(run):
    for argv in (
        ("notify", "--choices"),
        ("screenshot", "--choices"),
        ("sys-screensaver", "--choices"),
    ):
        assert run(*argv).rc == 1, argv


def test_backend_resolve_falls_back_to_auto_when_configured_missing(sh, box: Sandbox):
    r = sh(
        "import sys/volume\nsys_volume_backend_resolve pactl; printf '%s' \"$REPLY\"",
        env=box.bare_env("pactl"),
    )
    r.assert_rc(0)
    assert r.out.strip() == "wpctl", r


def test_backend_choices_omit_auto_and_only_locker_has_none(sh, box: Sandbox):
    r = sh("import sys/volume\nsys_volume_backend_choices")
    r.assert_rc(0)
    assert "auto" not in r.out_lines, r
    r = sh("import sys/wallpaper\nsys_wallpaper_backend_choices")
    r.assert_rc(0)
    assert "auto" not in r.out_lines and "none" not in r.out_lines, r
