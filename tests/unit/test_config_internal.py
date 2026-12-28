"""配置内部语义：列表拆分、空白处理、路径函数。

这些从 CLI 触达不到（`omakase config` 只回原字符串），所以走 sh() 调 lib/config/engine.sh 与 core/path。
"""

from __future__ import annotations

from support.omakase import Sandbox


def conf(box: Sandbox, text: str) -> None:
    box.write_conf(text)


def test_list_default_has_one_item(sh):
    r = sh("import config/engine\nomakase_conf_list mono_font_fallback").assert_rc(0)
    assert r.out_lines == ["Maple Mono Normal CN"], r


def test_list_keeps_glob_and_trims(sh, box: Sandbox):
    """引用号里的逗号列表：不展开 glob、去掉两端空白。"""
    conf(box, 'mono_font_fallback="*.conf, Maple*"\n')
    r = sh("import config/engine\nomakase_conf_list mono_font_fallback").assert_rc(0)
    assert r.out_lines == ["*.conf", "Maple*"], r


def test_list_accepts_space_separated(sh, box: Sandbox):
    conf(box, 'powermenu_advanced="lock, logout, back"\n')
    r = sh("import config/engine\nomakase_conf_list powermenu_advanced").assert_rc(0)
    assert r.out_lines == ["lock", "logout", "back"], r


def test_empty_value_falls_back(sh, box: Sandbox):
    conf(box, "screenshot_dir=\n")
    r = sh("import config/engine\nomakase_conf screenshot_dir fallback").assert_rc(0)
    assert r.out.strip() == "fallback", r


def test_plugin_defaults_trailing_space_trimmed(sh, box: Sandbox):
    plugin = box.root / "plugins-user" / "x"
    plugin.mkdir(parents=True)
    (plugin / "plugin.conf").write_text("id=x\nname=X\nbin=impl\n")
    (plugin / "defaults.conf").write_text("trail_key=7   \n")
    conf = box.config / "omakase" / "plugins.conf"
    conf.parent.mkdir(parents=True, exist_ok=True)
    conf.write_text("enabled=x\n")
    r = sh("import config/engine\nomakase_conf trail_key").assert_rc(0)
    assert r.out.strip() == "7", r


def test_path_config_dir_follows_xdg(sh, box: Sandbox):
    r = sh("import core/path\npath.config_dir").assert_rc(0)
    assert r.out.strip() == str(box.config / "omakase"), r


def test_render_dest_lands_in_sandbox(sh, box: Sandbox):
    r = sh("import theme/engine\ntheme_output_path rofi/x.rasi\nprintf '%s' \"$REPLY\"")
    r.assert_rc(0)
    assert r.out.strip() == str(box.config / "rofi" / "x.rasi"), r


def test_conf_var_matches_conf_and_keeps_default(sh, box: Sandbox):
    """进程内取值（themes 用）与打印版同值：都能落到调用方变量、空值回落默认。"""
    conf(box, "ui_font_size=17\nscreenshot_dir=\n")
    code = """import config/engine
omakase_conf_var size ui_font_size
omakase_conf_var dir screenshot_dir /tmp/shots
printf '%s|%s' "$size" "$dir"
"""
    r = sh(code).assert_rc(0)
    assert r.out == "17|/tmp/shots", r
