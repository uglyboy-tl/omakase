"""doctor 体检：模块检查异常处理与插件依赖检查。"""

from __future__ import annotations

from support.omakase import Sandbox


def test_run_check_turns_crash_into_error(sh):
    code = """import doctor/checks
_fail_check() { printf 'boom\\n' >&2; return 7; }
_doctor_run_check 'x.crash' core core _fail_check
"""
    r = sh(code).assert_rc(0)
    assert "检查失败（_fail_check：rc=7）：boom" in r.out, r


def _user_plugin_env(box: Sandbox, conf: str, toggle: str = "") -> dict[str, str]:
    repo = box.root / "empty-repo"
    user = box.root / "user-plugins"
    plugin = user / "demo"
    plugin.mkdir(parents=True)
    (plugin / "plugin.conf").write_text(conf)
    if toggle:
        script = plugin / "toggle"
        script.write_text("#!/bin/sh\n" + toggle)
        script.chmod(0o755)
    enabled = box.root / "plugins.conf"
    enabled.write_text("enabled=demo\n")
    return {
        "PLUGINS_REPO_DIR": str(repo),
        "PLUGINS_USER_DIR": str(user),
        "PLUGINS_CONF": str(enabled),
        "OMAKASE_PLUGIN_REPO_DIR": str(repo),
        "OMAKASE_PLUGIN_USER_DIR": str(user),
    }


CHECKS = "import doctor/checks plugin/registry plugin/toggle plugin/deps\ndoctor_check_plugins"


def test_plugin_missing_requires_reported(sh, box: Sandbox):
    env = _user_plugin_env(box, "id=demo\nname=演示\nrequires=definitely_missing\n")
    r = sh(CHECKS, env=env).assert_rc(0)
    assert "插件 demo（演示）不可用：依赖：definitely_missing" in r.out, r


def test_plugin_missing_depends_reported(sh, box: Sandbox):
    env = _user_plugin_env(box, "id=demo\nname=演示\ndepends=other\n")
    r = sh(CHECKS, env=env).assert_rc(0)
    assert "插件 demo（演示）不可用：前置插件：other" in r.out, r


def test_plugin_toggle_requires_missing_reported(sh, box: Sandbox):
    env = _user_plugin_env(
        box,
        "id=demo\nname=演示\n",
        toggle='[ "$1" = requires ] && printf "definitely_missing\\n"\n',
    )
    r = sh(CHECKS, env=env).assert_rc(0)
    assert "插件 demo 的开关不可用：缺 definitely_missing" in r.out, r
