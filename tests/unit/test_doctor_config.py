"""doctor 的配置自省：键枚举、默认值、重复键。

逻辑在 lib/doctor.sh 里，只给 doctor 用，所以走 sh() 调内部函数。
"""

from __future__ import annotations

from support.omakase import Sandbox


def test_conf_keys_include_known_keys(sh):
    r = sh('import config\nsource "$OMAKASE_HOME/lib/doctor.sh"\ndoctor_conf_keys').assert_rc(0)
    assert "screensaver_idle_seconds" in r.out
    assert "locker_command" in r.out


def test_conf_default_reads_declared_value(sh):
    r = sh('import config\nsource "$OMAKASE_HOME/lib/doctor.sh"\ndoctor_conf_default volume_step')
    r.assert_rc(0)
    assert r.out.strip() == "5", r


def test_conf_default_trims_trailing_space(sh, box: Sandbox):
    plugin = box.home / "plugins" / "x"
    plugin.mkdir(parents=True)
    (plugin / "defaults.conf").write_text("trail_key=7   \n")
    code = 'import config\nsource "$OMAKASE_HOME/lib/doctor.sh"\ndoctor_conf_default trail_key'
    r = sh(code, env={"OMAKASE_PLUGIN_USER_DIR": str(box.home / "plugins")})
    r.assert_rc(0)
    assert r.out.strip() == "7", r


def test_conf_duplicate_keys_are_reported(sh, box: Sandbox):
    root = box.home / "dup"
    for name, value in (("a", "1"), ("b", "2")):
        (root / name).mkdir(parents=True)
        (root / name / "defaults.conf").write_text(f"k={value}\n")
    code = 'import config\nsource "$OMAKASE_HOME/lib/doctor.sh"\ndoctor_conf_duplicate_keys'
    r = sh(code, env={"OMAKASE_PLUGIN_REPO_DIR": str(root)})
    r.assert_rc(0)
    assert "k" in r.out, r


def test_local_override_does_not_change_default(sh, box: Sandbox):
    """doctor 报的是「声明的默认值」，不是当前生效值。"""
    box.write_conf("volume_step=9\n")
    code = (
        "import config\n"
        'source "$OMAKASE_HOME/lib/doctor.sh"\n'
        'printf "%s|" "$(doctor_conf_default volume_step)" "$(omakase_conf volume_step)"'
    )
    r = sh(code).assert_rc(0)
    assert r.out.strip() == "5|9|", r
