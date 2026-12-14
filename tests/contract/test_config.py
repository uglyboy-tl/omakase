"""配置层对外可见的部分：默认值、插件默认值合并、本地覆盖、路径展开。

全部走 `omakase config <键>`，测的是用户能观察到的取值。
列表拆分、路径函数那些内部语义在 unit/test_config_internal.py。
"""

from __future__ import annotations

from support.omakase import Sandbox


def write_conf(box: Sandbox, text: str) -> None:
    box.write_conf(text)


def test_defaults(run):
    r = run("config", "ui_font_family", "volume_step").assert_rc(0)
    assert r.out_lines == ["sans", "5"], r


def test_plugin_defaults_are_merged(run):
    """插件目录里的 defaults.conf 也算默认值（volume / powermenu 各带一份）。"""
    r = run("config", "volume_step", "powermenu_advanced").assert_rc(0)
    assert r.out_lines == ["5", "lock,logout,back"], r


def test_unknown_key_prints_nothing(run):
    r = run("config", "no_such_key").assert_rc(0)
    assert r.out.strip() == "", r


def test_local_conf_overrides_only_what_it_sets(run, box: Sandbox):
    write_conf(box, "volume_step=8\nscreenshot_dir=~/shots\n")
    r = run("config", "volume_step", "screenshot_dir", "ui_font_family").assert_rc(0)
    assert r.out_lines == ["8", str(box.home / "shots"), "sans"], r


def test_empty_value_falls_back_to_caller_default(run, box: Sandbox):
    """空值不是「退回 defaults 里的值」，而是「未设置」——退回调用方给的默认值。

    CLI 不传默认值，所以 `omakase config ui_font_family` 给的是空。
    """
    assert run("config", "ui_font_family").out.strip() == "sans"
    write_conf(box, "ui_font_family=\n")
    assert run("config", "ui_font_family").out.strip() == ""


def test_config_follows_xdg(run, box: Sandbox):
    """配置只从沙盒里的 XDG 读，不碰真实 ~/.config。"""
    write_conf(box, "ui_font_family=SandboxFont\n")
    assert run("config", "ui_font_family").out.strip() == "SandboxFont"
