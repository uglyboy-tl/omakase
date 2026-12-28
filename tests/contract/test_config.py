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


def test_config_set_updates_in_place_and_preserves_other_lines(run, box: Sandbox):
    write_conf(box, "# 注释\nvolume_step=7\nui_font_family=OldFont\n")
    run("config", "set", "ui_font_family", "Sarasa UI SC").assert_rc(0)
    text = (box.config / "omakase" / "local.conf").read_text()
    assert "# 注释" in text and "volume_step=7" in text, text
    assert "ui_font_family=OldFont" not in text, text
    assert 'ui_font_family="Sarasa UI SC"' in text, text
    assert run("config", "ui_font_family").out.strip() == "Sarasa UI SC"
    assert box.files() == {"config/omakase/local.conf"}, box.files()


def test_config_set_appends_missing_key_and_quotes_values(run, box: Sandbox):
    write_conf(box, "volume_step=8\n")
    value = "a 'quoted' $HOME value"
    run("config", "set", "screenshot_dir", value).assert_rc(0)
    text = (box.config / "omakase" / "local.conf").read_text()
    assert "volume_step=8" in text, text
    assert "screenshot_dir=\"a 'quoted' \\$HOME value\"" in text, text
    assert run("config", "screenshot_dir").out.strip() == value


def test_config_set_escapes_quotes_backticks_and_backslashes(run, box: Sandbox):
    value = r'say "hi" `cmd` $HOME \ end'
    run("config", "set", "screenshot_dir", value).assert_rc(0)
    text = (box.config / "omakase" / "local.conf").read_text()
    expected = r'screenshot_dir="say \"hi\" \`cmd\` \$HOME \\ end"' + "\n"
    assert text == expected, text
    assert run("config", "screenshot_dir").out.strip() == value


def test_config_set_rejects_bad_key_or_unknown_key(run, box: Sandbox):
    r = run("config", "set", "Bad-Key", "x").assert_rc(1)
    assert "不合法" in r.err, r
    r = run("config", "set", "no_such_key", "x").assert_rc(1)
    assert "未知配置键" in r.err, r
    assert not (box.config / "omakase" / "local.conf").exists()


def test_config_set_requires_key_and_value(run, box: Sandbox):
    r = run("config", "set").assert_rc(1)
    assert "用法" in r.err, r
    r = run("config", "set", "volume_step").assert_rc(1)
    assert "用法" in r.err, r


def test_config_set_default_removes_local_key(run, box: Sandbox):
    write_conf(box, "# 保留注释\nvolume_step=9\nui_font_family=OldFont\n")
    run("config", "set", "volume_step", "5").assert_rc(0)
    text = (box.config / "omakase" / "local.conf").read_text()
    assert "volume_step=" not in text, text
    assert "# 保留注释" in text and "ui_font_family=OldFont" in text, text
    assert run("config", "volume_step").out.strip() == "5"


def test_config_set_default_does_not_create_local_conf(run, box: Sandbox):
    run("config", "set", "ui_font_size", "12").assert_rc(0)
    assert not (box.config / "omakase" / "local.conf").exists()


def test_config_set_plugin_default_removes_key(run, box: Sandbox):
    write_conf(box, "bluetooth_scan_seconds=20\n")
    run("config", "set", "bluetooth_scan_seconds", "10").assert_rc(0)
    assert "bluetooth_scan_seconds=" not in (box.config / "omakase" / "local.conf").read_text()
    assert run("config", "bluetooth_scan_seconds").out.strip() == "10"


def test_config_reset_removes_key_and_validates(run, box: Sandbox):
    write_conf(box, "volume_backend=pactl\nvolume_step=7\n")
    run("config", "reset", "volume_backend").assert_rc(0)
    text = (box.config / "omakase" / "local.conf").read_text()
    assert "volume_backend=" not in text and "volume_step=7" in text, text
    assert run("config", "volume_backend").out.strip() == "auto"
    assert run("config", "reset", "no_such_key").assert_rc(1)
    assert run("config", "reset").assert_rc(1)


def test_plugin_defaults_and_key_lookup_accept_last_line_without_newline(run, box: Sandbox):
    repo = box.root / "repo-plugins"
    plugin = repo / "p"
    plugin.mkdir(parents=True)
    (plugin / "plugin.conf").write_text("id=p\nname=p\n")
    (plugin / "defaults.conf").write_text("trail_key=last")
    env = {"PLUGINS_REPO_DIR": str(repo), "PLUGINS_USER_DIR": str(box.root / "user-plugins")}
    assert run("config", "trail_key", env=env).out.strip() == "last"
    run("config", "set", "trail_key", "changed", env=env).assert_rc(0)
    assert run("config", "trail_key", env=env).out.strip() == "changed"


def test_plugin_defaults_follow_effective_plugin_and_fallback(run, box: Sandbox):
    repo = box.root / "repo-plugins"
    user = box.root / "user-plugins"
    for root in (repo, user):
        plugin = root / "p"
        plugin.mkdir(parents=True)
        (plugin / "plugin.conf").write_text("id=p\nname=p\n")
    (repo / "p" / "defaults.conf").write_text("p_key=repo\nrepo_only=1\n")
    (user / "p" / "defaults.conf").write_text("p_key=user\nuser_only=2\n")
    conf = box.root / "plugins.conf"
    env = {
        "PLUGINS_REPO_DIR": str(repo),
        "PLUGINS_USER_DIR": str(user),
        "PLUGINS_CONF": str(conf),
    }
    assert run("config", "p_key", "repo_only", "user_only", env=env).out_lines == ["repo", "1", ""]
    conf.write_text("enabled=p\n")
    assert run("config", "p_key", "repo_only", "user_only", env=env).out_lines == ["user", "1", "2"]
    assert run("config", "set", "repo_only", "x", env=env).rc == 0
    assert run("config", "set", "user_only", "3", env=env).rc == 0
