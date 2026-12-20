"""统一后端配置：域列表、可用候选、校验写入与恢复默认。"""

from __future__ import annotations

from support.omakase import Sandbox


def test_backend_lists_domains_and_current_values(run):
    r = run("backend").assert_rc(0)
    rows = [line.split("\t") for line in r.out_lines]
    assert rows == [
        ["wallpaper", "壁纸后端", "feh"],
        ["osd", "OSD 后端", "notify-send"],
        ["screenshot", "截图后端", "builtin"],
        ["locker", "锁屏后端", "无可用"],
        ["volume", "音量后端", "wpctl"],
        ["brightness", "亮度后端", "ddcutil"],
    ], r


def test_backend_set_validates_available_choices_and_resets(run, box: Sandbox):
    run("backend", "screenshot", "maim").assert_rc(0)
    assert run("config", "screenshot_backend").out.strip() == "maim"
    run("backend", "--reset", "screenshot").assert_rc(0)
    assert run("config", "screenshot_backend").out.strip() == "auto"


def test_backend_choices_reflect_availability(run, box: Sandbox):
    env = box.bare_env("maim", "pactl", "brightnessctl")
    r = run("backend", "screenshot", env=env).assert_rc(0)
    assert "maim" not in r.out_lines
    assert "builtin" in r.out_lines
    r = run("backend", "volume", env=env).assert_rc(0)
    assert r.out_lines == ["wpctl", "amixer"], r
    r = run("backend", "brightness", env=env).assert_rc(0)
    assert r.out_lines == ["ddcutil", "xbacklight"], r


def test_backend_rejects_invalid_and_unavailable_values(run, box: Sandbox):
    r = run("backend", "osd", "bogus")
    assert r.rc == 1
    assert "osd_backend 只能是" in r.err, r
    r = run("backend", "osd", "auto")
    assert r.rc == 1
    assert "--reset" in r.err, r
    r = run("backend", "osd", "")
    assert r.rc == 1
    assert "不能为空" in r.err, r
    env = box.bare_env("maim")
    r = run("backend", "screenshot", "maim", env=env)
    assert r.rc == 1
    assert "maim" in r.err, r
    assert not (box.config / "omakase" / "local.conf").exists()


def test_backend_volume_brightness_set_and_reset(run, box: Sandbox):
    run("backend", "volume", "pactl").assert_rc(0)
    assert run("config", "volume_backend").out.strip() == "pactl"
    run("backend", "--reset", "volume").assert_rc(0)
    assert run("config", "volume_backend").out.strip() == "auto"
    run("backend", "brightness", "brightnessctl").assert_rc(0)
    assert run("config", "brightness_backend").out.strip() == "brightnessctl"
    run("backend", "--reset", "brightness").assert_rc(0)
    assert run("config", "brightness_backend").out.strip() == "auto"


def test_backend_unknown_domain_fails(run):
    r = run("backend", "nope").assert_rc(1)
    assert "未知后端域" in r.err, r


def test_old_api_choice_flags_are_removed(run):
    for argv in (
        ("notify", "--choices"),
        ("screenshot", "--choices"),
        ("sys-wallpaper", "--choices"),
        ("sys-screensaver", "--choices"),
    ):
        assert run(*argv).rc == 1, argv


def test_backend_resolve_falls_back_to_auto_when_configured_missing(sh, box: Sandbox):
    r = sh("import sys/volume\nsys_volume_backend resolve pactl", env=box.bare_env("pactl"))
    r.assert_rc(0)
    assert r.out.strip() == "wpctl", r


def test_backend_choices_omit_auto_and_only_locker_has_none(sh, box: Sandbox):
    r = sh("import sys/volume\nsys_volume_backend resolve --choices")
    r.assert_rc(0)
    assert "auto" not in r.out_lines, r
    r = sh("import sys/wallpaper\nsys_wallpaper_backend resolve --choices")
    r.assert_rc(0)
    assert "auto" not in r.out_lines and "none" not in r.out_lines, r
