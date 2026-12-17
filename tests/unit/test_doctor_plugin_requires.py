"""doctor 的插件 requires：空列占位与 plugin/toggle 覆盖关系。"""

from __future__ import annotations

from support.omakase import Sandbox

PRELUDE = "import doctor/cli\n"


def test_requires_covers_examples(sh):
    rows = [
        # <plugin> <toggle> <期望 rc>
        ("a|b", "a|b", 0),
        ("a", "a", 0),
        ("a|b", "a b", 0),
        ("a b", "a b", 0),
        ("a|b", "", 1),
        ("a", "a|b", 1),
        ("a b", "a", 1),
    ]
    lines = "\n".join(f"_requires_covers {p!r} {t!r} && echo ok || echo bad" for p, t, _ in rows)
    out = sh(PRELUDE + lines).assert_rc(0)
    assert out.out.splitlines() == ["ok" if rc == 0 else "bad" for _, _, rc in rows], out


def test_plugin_scan_keeps_requires_when_bin_empty(sh, box: Sandbox):
    repo = box.root / "repo"
    user = box.root / "user"
    (repo / "pure").mkdir(parents=True)
    (repo / "list.conf").write_text("pure\n")
    user.mkdir()
    (repo / "pure" / "plugin.conf").write_text("id=pure\nname=纯开关\nrequires=foo|bar\n")
    (repo / "pure" / "toggle").write_text("#!/bin/sh\nexit 0\n")
    (repo / "pure" / "toggle").chmod(0o755)
    env = {"PLUGINS_REPO_DIR": str(repo), "PLUGINS_USER_DIR": str(user)}
    r = sh(PRELUDE + "doctor_plugin_scan", env=env).assert_rc(0)
    cols = r.out.strip().split("\t")
    assert cols == ["pure", str(repo / "pure"), "1", "纯开关", "-", "foo|bar"], cols
    deps = sh(PRELUDE + "_deps_plugin_rows", env=env).assert_rc(0)
    assert deps.out.strip() == "plugin/pure\tbad\tcmd:foo|bar\tpure", deps.out


def test_plugin_scan_keeps_columns_when_name_empty(sh, box: Sandbox):
    repo = box.root / "repo"
    user = box.root / "user"
    (repo / "bad").mkdir(parents=True)
    (repo / "list.conf").write_text("bad\n")
    user.mkdir()
    (repo / "bad" / "plugin.conf").write_text("id=bad\nrequires=foo\n")
    env = {"PLUGINS_REPO_DIR": str(repo), "PLUGINS_USER_DIR": str(user)}
    r = sh(PRELUDE + "doctor_plugin_scan", env=env).assert_rc(0)
    cols = r.out.strip().split("\t")
    assert cols == ["bad", str(repo / "bad"), "1", "-", "-", "foo"], cols
