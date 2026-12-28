"""插件顺序：内置按目录顺序在前，用户插件排后（覆盖内置的就地替换），再按 enabled/目录名。"""

from __future__ import annotations

PRELUDE = "import plugin/registry\n"


def make_plugin(root, pid: str) -> None:
    (root / pid).mkdir(parents=True)
    (root / pid / "plugin.conf").write_text(f"id={pid}\nname={pid}\n")


def test_builtins_follow_directory_order(sh, box):
    user = box.root / "user"
    repo = box.root / "repo"
    user.mkdir()
    repo.mkdir()
    for pid in ("c", "a", "b"):
        make_plugin(repo, pid)
    make_plugin(user, "u")
    env = {"PLUGINS_USER_DIR": str(user), "PLUGINS_REPO_DIR": str(repo)}
    r = sh(PRELUDE + "plugin_scan_dirs", env=env).assert_rc(0)
    ids = [line.split("\t")[0] for line in r.out.splitlines()]
    assert ids == ["a", "b", "c", "u"], ids


def test_user_plugins_follow_enabled_order_then_directory_order(sh, box):
    user = box.root / "user"
    repo = box.root / "repo"
    user.mkdir()
    repo.mkdir()
    for pid, dname in (("u1", "dir-a"), ("u2", "dir-b"), ("u3", "dir-c")):
        (user / dname).mkdir()
        (user / dname / "plugin.conf").write_text(f"id={pid}\nname={pid}\n")
    make_plugin(repo, "r1")
    conf = box.root / "plugins.conf"
    conf.write_text("enabled=u3 missing u1\n")
    env = {
        "PLUGINS_USER_DIR": str(user),
        "PLUGINS_REPO_DIR": str(repo),
        "PLUGINS_CONF": str(conf),
    }
    r = sh(PRELUDE + "plugin_scan_dirs", env=env).assert_rc(0)
    ids = [line.split("\t")[0] for line in r.out.splitlines()]
    assert ids == ["r1", "u3", "u1", "u2"], ids


def test_user_plugin_overriding_builtin_keeps_builtin_position(sh, box):
    user = box.root / "user"
    repo = box.root / "repo"
    user.mkdir()
    repo.mkdir()
    for pid in ("a", "b", "c"):
        make_plugin(repo, pid)
    (user / "other").mkdir()
    (user / "other" / "plugin.conf").write_text("id=b\nname=用户版 b\n")
    make_plugin(user, "u")
    conf = box.root / "plugins.conf"
    conf.write_text("enabled=b\n")
    env = {
        "PLUGINS_USER_DIR": str(user),
        "PLUGINS_REPO_DIR": str(repo),
        "PLUGINS_CONF": str(conf),
    }
    r = sh(PRELUDE + "plugin_scan_dirs", env=env).assert_rc(0)
    rows = [line.split("\t") for line in r.out.splitlines()]
    assert [(row[0], row[1], row[2]) for row in rows] == [
        ("a", str(repo / "a"), "1"),
        ("b", str(user / "other"), "0"),
        ("c", str(repo / "c"), "1"),
        ("u", str(user / "u"), "0"),
    ], rows
