"""内置插件清单：list.conf 顺序、缺失当空；用户插件按 enabled 顺序再按目录名。"""

from __future__ import annotations

PRELUDE = "import plugin/common\n"


def make_plugin(root, pid: str) -> None:
    (root / pid).mkdir(parents=True)
    (root / pid / "plugin.conf").write_text(f"id={pid}\nname={pid}\n")


def test_list_conf_orders_builtins(sh, box):
    user = box.root / "user"
    repo = box.root / "repo"
    user.mkdir()
    repo.mkdir()
    for pid in ("a", "b", "c"):
        make_plugin(repo, pid)
    make_plugin(user, "u")
    (repo / "list.conf").write_text("c\na\n")
    env = {"PLUGINS_USER_DIR": str(user), "PLUGINS_REPO_DIR": str(repo)}
    r = sh(PRELUDE + "plugin_scan_dirs", env=env).assert_rc(0)
    ids = [line.split("\t")[0] for line in r.out.splitlines()]
    assert ids == ["u", "c", "a"], ids


def test_without_list_conf_treats_builtins_empty(sh, box):
    user = box.root / "user"
    repo = box.root / "repo"
    user.mkdir()
    repo.mkdir()
    for pid in ("b", "a"):
        make_plugin(repo, pid)
    env = {"PLUGINS_USER_DIR": str(user), "PLUGINS_REPO_DIR": str(repo)}
    r = sh(PRELUDE + "plugin_scan_dirs", env=env).assert_rc(0)
    assert r.out == "", r


def test_user_plugins_follow_enabled_order_then_directory_order(sh, box):
    user = box.root / "user"
    repo = box.root / "repo"
    user.mkdir()
    repo.mkdir()
    for pid, dname in (("u1", "dir-a"), ("u2", "dir-b"), ("u3", "dir-c")):
        (user / dname).mkdir()
        (user / dname / "plugin.conf").write_text(f"id={pid}\nname={pid}\n")
    make_plugin(repo, "r1")
    (repo / "list.conf").write_text("r1\n")
    conf = box.root / "plugins.conf"
    conf.write_text("enabled=u3 missing u1\n")
    env = {
        "PLUGINS_USER_DIR": str(user),
        "PLUGINS_REPO_DIR": str(repo),
        "PLUGINS_CONF": str(conf),
    }
    r = sh(PRELUDE + "plugin_scan_dirs", env=env).assert_rc(0)
    ids = [line.split("\t")[0] for line in r.out.splitlines()]
    assert ids == ["u3", "u1", "u2", "r1"], ids
