"""doctor 的解析纯函数：polybar include 展开与模块引用检查。"""

from __future__ import annotations

from support.omakase import Sandbox

PRELUDE = "import doctor/wiring\n"


def test_polybar_include_value_strips_comment_and_space(sh):
    code = """import doctor/wiring
_polybar_include_value 'include-file = $HOME/x.ini ; 说明'
printf '|%s|' "$(_polybar_include_value 'include-file = ~/y.ini')"
_polybar_include_value 'bar/main = x' || printf 'miss'
"""
    r = sh(code).assert_rc(0)
    assert r.out == "$HOME/x.ini\n|~/y.ini|miss", r


def test_polybar_collect_and_missing_modules(sh, box: Sandbox):
    poly = box.home / "polybar"
    (poly / "modules").mkdir(parents=True)
    nested = poly / "modules" / "a.ini"
    nested.write_text("[module/a]\ntype = custom\n")
    main = poly / "config.ini"
    main.write_text(
        "include-file = ~/polybar/modules/a.ini\n"
        "[bar/main]\n"
        "modules-left = a ghost\n"
        "modules-right = b\n"
    )
    code = f"""{PRELUDE}
mapfile -t files < <(_polybar_collect_files {main})
printf 'F:%s\\n' "${{files[@]}}"
mapfile -t miss < <(_polybar_missing_modules "${{files[@]}}")
printf 'M:%s\\n' "${{miss[@]}}"
"""
    r = sh(code).assert_rc(0)
    assert f"F:{main}" in r.out, r
    assert f"F:{nested}" in r.out, r
    miss = [line[2:] for line in r.out.splitlines() if line.startswith("M:")]
    assert miss == ["b", "ghost"], miss


def test_plugin_conf_keys_scans_omakase_config_form(sh, box: Sandbox):
    defaults = box.root / "defaults.conf"
    defaults.write_text("known_key=1\n")
    repo = box.root / "plugins-repo"
    user = box.root / "plugins-user"
    user.mkdir()
    plugin = repo / "p"
    plugin.mkdir(parents=True)
    (plugin / "plugin.conf").write_text("id=p\nname=P\nbin=impl\n")
    (plugin / "impl").write_text("#!/usr/bin/env bash\nomakase config known_key missing_key\n")
    (plugin / "impl").chmod(0o755)
    env = {
        "OMAKASE_CONF_DEFAULTS_FILE": str(defaults),
        "PLUGINS_REPO_DIR": str(repo),
        "PLUGINS_USER_DIR": str(user),
        "OMAKASE_PLUGIN_REPO_DIR": str(repo),
        "OMAKASE_PLUGIN_USER_DIR": str(user),
    }
    r = sh("import doctor/plugin\ndoctor_plugin_conf_keys", env=env).assert_rc(0)
    assert "p:missing_key" in r.out, r
    assert "known_key" not in r.out, r
