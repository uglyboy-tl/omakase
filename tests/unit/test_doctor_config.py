"""doctor 的配置自省：键枚举、默认值、重复键。

逻辑在 lib/doctor/*.sh 里，只给 doctor 用，所以走 sh() 调内部函数。
"""

from __future__ import annotations

from support.omakase import Sandbox


def test_conf_keys_include_known_keys(sh):
    r = sh("import config/engine\nimport doctor/config\ndoctor_conf_keys").assert_rc(0)
    assert "screensaver_idle_seconds" in r.out
    assert "locker_backend" in r.out


def test_conf_default_reads_declared_value(sh):
    r = sh("import config/engine\nimport doctor/config\ndoctor_conf_default volume_step")
    r.assert_rc(0)
    assert r.out.strip() == "5", r


def test_conf_default_trims_trailing_space(sh, box: Sandbox):
    root = box.home / "plugins"
    plugin = root / "x"
    plugin.mkdir(parents=True)
    (plugin / "defaults.conf").write_text("trail_key=7   \n")
    code = "import config/engine\nimport doctor/config\ndoctor_conf_default trail_key"
    r = sh(
        code,
        env={
            "PLUGINS_REPO_DIR": str(root),
            "OMAKASE_PLUGIN_REPO_DIR": str(root),
        },
    )
    r.assert_rc(0)
    assert r.out.strip() == "7", r


def test_conf_duplicate_keys_are_reported(sh, box: Sandbox):
    root = box.home / "dup"
    for name, value in (("a", "1"), ("b", "2")):
        (root / name).mkdir(parents=True)
        (root / name / "defaults.conf").write_text(f"k={value}\n")
    code = "import config/engine\nimport doctor/config\ndoctor_conf_duplicate_keys"
    r = sh(code, env={"OMAKASE_PLUGIN_REPO_DIR": str(root)})
    r.assert_rc(0)
    assert "k" in r.out, r


def test_local_override_does_not_change_default(sh, box: Sandbox):
    """doctor 报的是「声明的默认值」，不是当前生效值。"""
    box.write_conf("volume_step=9\n")
    code = (
        "import config/engine\n"
        "import doctor/config\n"
        'printf "%s|" "$(doctor_conf_default volume_step)" "$(omakase_conf volume_step)"'
    )
    r = sh(code).assert_rc(0)
    assert r.out.strip() == "5|9|", r


def test_bad_defaults_lines_are_reported(sh, box: Sandbox):
    root = box.home / "bad"
    root.mkdir()
    (root / "defaults.conf").write_text("ok=1\nbroken line\nBad-Key=2\n")
    code = "import config/engine\nimport doctor/config\ndoctor_conf_bad_defaults"
    r = sh(
        code,
        env={
            "OMAKASE_CONF_DEFAULTS_FILE": str(root / "defaults.conf"),
            "PLUGINS_REPO_DIR": str(box.home / "none"),
            "PLUGINS_USER_DIR": str(box.home / "none2"),
            "OMAKASE_PLUGIN_REPO_DIR": str(box.home / "none"),
            "OMAKASE_PLUGIN_USER_DIR": str(box.home / "none2"),
        },
    ).assert_rc(0)
    assert "缺少 =" in r.out, r
    assert "Bad-Key=2" in r.out, r


def test_config_syntax_error_is_reported(sh, box: Sandbox):
    box.write_conf("broken=(\n")
    r = sh("import doctor/config\ndoctor_check_config").assert_rc(0)
    assert "配置语法错误" in r.out, r


def test_bad_locker_backend_is_reported(sh, box: Sandbox):
    box.write_conf("locker_backend=bogus\n")
    r = sh("import doctor/checks\ndoctor_check_capabilities").assert_rc(0)
    assert "locker_backend" in r.out and "bogus" in r.out, r


def test_bad_backend_value_is_reported(sh, box: Sandbox):
    box.write_conf("volume_backend=wpctl2\n")
    r = sh("import doctor/checks\ndoctor_check_capabilities").assert_rc(0)
    assert "volume_backend" in r.out and "wpctl2" in r.out, r


def test_unavailable_configured_backend_warns_fallback(sh, box: Sandbox):
    box.write_conf("volume_backend=wpctl\n")
    r = sh("import doctor/checks\ndoctor_check_capabilities", env=box.bare_env("wpctl")).assert_rc(
        0
    )
    assert "回退 pactl" in r.out, r


def test_capability_without_any_backend_reports_error(sh, box: Sandbox):
    r = sh(
        "import doctor/checks\ndoctor_check_capabilities",
        env=box.bare_env("wpctl", "pactl", "amixer"),
    ).assert_rc(0)
    assert "音量后端 没有可用后端" in r.out, r


def test_locker_none_available_without_screensaver_service(sh, box: Sandbox, script):
    box.write_conf("locker_backend=none\n")
    script("systemctl", "exit 3\n")
    r = sh("import doctor/checks\ndoctor_check_capabilities", env=box.bare_env()).assert_rc(0)
    assert "锁屏" not in r.out, r


def test_old_osd_backend_key_has_rename_hint(sh, box: Sandbox):
    box.write_conf("osd_backend=dunstify\n")
    r = sh("import doctor/config\ndoctor_check_config").assert_rc(0)
    assert "notify_backend" in r.out and "osd_backend" in r.out, r


def test_unquoted_space_in_value_is_reported(sh, box: Sandbox):
    box.write_conf("ui_font_family=Sarasa UI SC\n")
    r = sh("import doctor/config\ndoctor_check_config").assert_rc(0)
    assert "没加引号" in r.out, r


def test_escaped_or_quoted_spaces_are_accepted(sh, box: Sandbox):
    box.write_conf('ui_font_family=更纱黑体\\ UI\\ SC\nmono_font_fallback="A B, C"\n')
    r = sh("import doctor/config\ndoctor_check_config").assert_rc(0)
    assert "没加引号" not in r.out, r


def test_indented_comment_is_ignored(sh, box: Sandbox):
    box.write_conf("  # 缩进注释\nvolume_step=5\n")
    r = sh("import doctor/config\ndoctor_check_config").assert_rc(0)
    assert "没有 `=`" not in r.out, r


def test_conf_default_trims_leading_space(sh, box: Sandbox):
    root = box.home / "lead"
    root.mkdir()
    (root / "defaults.conf").write_text("k= 5\n")
    code = "import config/engine\nimport doctor/config\ndoctor_conf_default k"
    r = sh(
        code,
        env={
            "OMAKASE_CONF_DEFAULTS_FILE": str(root / "defaults.conf"),
            "PLUGINS_REPO_DIR": str(box.home / "none"),
            "PLUGINS_USER_DIR": str(box.home / "none2"),
            "OMAKASE_PLUGIN_REPO_DIR": str(box.home / "none"),
            "OMAKASE_PLUGIN_USER_DIR": str(box.home / "none2"),
        },
    ).assert_rc(0)
    assert r.out == "5", r


def test_duplicate_keys_with_empty_layers_returns_zero(sh, box: Sandbox):
    code = "import config/engine\nimport doctor/config\ndoctor_conf_duplicate_keys"
    r = sh(
        code,
        env={
            "PLUGINS_REPO_DIR": str(box.home / "no1"),
            "PLUGINS_USER_DIR": str(box.home / "no2"),
            "OMAKASE_PLUGIN_REPO_DIR": str(box.home / "no1"),
            "OMAKASE_PLUGIN_USER_DIR": str(box.home / "no2"),
        },
    ).assert_rc(0)
    assert r.out == "", r


def test_doctor_config_follows_effective_plugin_defaults(sh, box: Sandbox):
    repo = box.root / "repo"
    user = box.root / "user"
    for root in (repo, user):
        plugin = root / "p"
        plugin.mkdir(parents=True)
        (plugin / "plugin.conf").write_text("id=p\nname=p\n")
    (repo / "p" / "defaults.conf").write_text("p_key=repo\nrepo_only=1\n")
    (user / "p" / "defaults.conf").write_text("p_key=user\nuser_only=2\n")
    conf = box.root / "plugins.conf"
    code = (
        "import config/engine\n"
        "import doctor/config\n"
        'keys="$(doctor_conf_keys)"\n'
        "grep -qx repo_only <<< \"$keys\" && printf 'repo_key;' || printf 'no_repo_key;'\n"
        "grep -qx user_only <<< \"$keys\" && printf 'user_key;' || printf 'no_user_key;'\n"
        'printf "%s;" "$(doctor_conf_default p_key)"\n'
        'printf "%s" "$(doctor_conf_default repo_only)"'
    )
    env = {
        "PLUGINS_REPO_DIR": str(repo),
        "PLUGINS_USER_DIR": str(user),
        "PLUGINS_CONF": str(conf),
        "OMAKASE_PLUGIN_REPO_DIR": str(repo),
        "OMAKASE_PLUGIN_USER_DIR": str(user),
    }
    r = sh(code, env=env).assert_rc(0)
    assert r.out == "repo_key;no_user_key;repo;1", r.out
    conf.write_text("enabled=p\n")
    r = sh(code, env=env).assert_rc(0)
    assert r.out == "repo_key;user_key;user;1", r.out
