"""插件引擎对外可见的部分：发现、状态、启停、装配产物、执行、菜单、路径。

插件目录用 PLUGINS_* 环境变量指到沙盒；仓库里的真插件不参与。
内部函数（字段解析、槽位推断、校验）在 unit/test_plugin_internal.py。
"""

from __future__ import annotations

import pathlib

import pytest

from support.omakase import Sandbox

FIRST_PARTY = ["alpha", "anydep", "barp", "beta", "fieldy", "menup", "shared"]


@pytest.fixture
def plugins(box: Sandbox) -> dict[str, str]:
    """仓库 7 个 + 用户 4 个：覆盖同名、目录名与 id 不同、缺依赖、第三方改名。"""
    repo = box.root / "repo-plugins"
    user = box.root / "user-plugins"
    repo.mkdir()
    user.mkdir()

    def mk(root, pid, extra="", where="repo"):
        directory = root / pid
        directory.mkdir()
        lines = [f"id={pid}", f"name={pid}"]
        if extra:
            lines.append(extra.rstrip("\n"))
        (directory / "plugin.conf").write_text("\n".join(lines) + "\nbin=impl\n")
        impl = directory / "impl"
        impl.write_text("#!/usr/bin/env bash\nprintf '%s\\n' \"$*\"\n")
        impl.chmod(0o755)
        return directory

    mk(repo, "alpha")
    mk(repo, "beta", "requires=definitely_not_a_command")
    mk(repo, "anydep", "requires=definitely_not_a_command|bash")
    mk(repo, "shared")
    barp = mk(repo, "barp")
    (barp / "polybar.ini").write_text("[module/barp]\ntype = custom/text\n")
    mk(repo, "menup", "menu_label=插件菜单")
    fieldy = mk(repo, "fieldy", "menu_label=字段菜单")
    (fieldy / "plugin.conf").write_text(
        "id=fieldy\nname=字段  测试\nmenu_label=字段菜单\nbin=impl\n"
    )

    mk(user, "gamma", where="user")
    delta = mk(user, "delta", "menu_label=第三方项", where="user")
    (delta / "polybar.ini").write_text("[module/delta]\ntype = custom/text\ncontent = hi\n")
    (delta / "bindings.sxhkd").write_text("super + y\n\tomakase plugin run delta\n")
    mk(user, "shared", where="user")
    (user / "shared" / "plugin.conf").write_text("id=shared\nname=用户版\nbin=impl\n")
    # 目录名与 id 无关：覆盖第一方 barp 的第三方版
    other = mk(user, "other-dir", where="user")
    (other / "plugin.conf").write_text("id=barp\nname=用户改过的 barp\nbin=impl\n")
    renamed = mk(user, "renamed-dir", where="user")
    (renamed / "plugin.conf").write_text("id=oddname\nname=目录名无关\nbin=impl\n")

    return {
        "PLUGINS_REPO_DIR": str(repo),
        "PLUGINS_USER_DIR": str(user),
        "PLUGINS_CONF": str(box.config / "omakase" / "plugins.conf"),
        "PLUGINS_POLYBAR_OUT": str(box.config / "omakase" / "polybar" / "plugins.ini"),
        "PLUGINS_SXHKD_OUT": str(box.config / "omakase" / "hooks" / "plugins.sxhkd"),
    }


def listed(run, env) -> dict[str, list[str]]:
    """`plugin list` → {id: [状态, 说明]}。"""
    rows = {}
    for line in run("plugin", "list", env=env).assert_rc(0).out_lines:
        parts = line.split()
        rows[parts[0]] = parts[1:]
    return rows


def test_discovers_all_plugins(run, plugins):
    rows = listed(run, plugins)
    assert sorted(rows) == sorted([*FIRST_PARTY, "gamma", "delta", "oddname"]), sorted(rows)


def test_user_override_wins_when_enabled_and_falls_back_when_disabled(run, plugins):
    info = run("plugin", "info", "shared", env=plugins).assert_rc(0).out
    assert plugins["PLUGINS_REPO_DIR"] in info, info
    run("plugin", "enable", "shared", env=plugins).assert_rc(0)
    info = run("plugin", "info", "shared", env=plugins).assert_rc(0).out
    assert plugins["PLUGINS_USER_DIR"] in info and "用户版" in info, info
    run("plugin", "disable", "shared", env=plugins).assert_rc(0)
    info = run("plugin", "info", "shared", env=plugins).assert_rc(0).out
    assert plugins["PLUGINS_REPO_DIR"] in info, info


def test_id_is_independent_of_directory_name(run, box: Sandbox, plugins):
    info = run("plugin", "info", "oddname", env=plugins).assert_rc(0).out
    assert "目录名无关" in info, info
    # 目录叫 other-dir 也能覆盖第一方的 barp；启用前用仓库版，启用后覆盖
    assert plugins["PLUGINS_REPO_DIR"] in run("plugin", "info", "barp", env=plugins).out
    run("plugin", "enable", "barp", env=plugins).assert_rc(0)
    assert plugins["PLUGINS_USER_DIR"] in run("plugin", "info", "barp", env=plugins).out
    run("plugin", "disable", "barp", env=plugins).assert_rc(0)
    assert plugins["PLUGINS_REPO_DIR"] in run("plugin", "info", "barp", env=plugins).out


@pytest.mark.parametrize(
    "pid,state",
    [
        ("alpha", "bundled"),
        ("beta", "blocked"),
        ("anydep", "bundled"),  # 任一依赖满足即可用
        ("barp", "bundled"),  # 用户覆盖未启用，回落仓库第一方
        ("gamma", "disabled"),
    ],
)
def test_plugin_states(run, plugins, pid: str, state: str):
    assert listed(run, plugins)[pid][0] == state


def test_disabled_user_override_is_marked_in_list(run, plugins):
    lines = run("plugin", "list", env=plugins).assert_rc(0).out_lines
    barp = next(line for line in lines if line.startswith("barp "))
    assert "用户覆盖未启用" in barp, barp
    run("plugin", "enable", "barp", env=plugins).assert_rc(0)
    lines = run("plugin", "list", env=plugins).assert_rc(0).out_lines
    barp = next(line for line in lines if line.startswith("barp "))
    assert "覆盖第一方" in barp and "用户覆盖未启用" not in barp, barp


def test_blocked_state_names_missing_dependency(run, plugins):
    lines = run("plugin", "list", env=plugins).out_lines
    line = next(row for row in lines if row.startswith("beta "))
    assert "definitely_not_a_command" in line, line


@pytest.mark.parametrize("sub", ["enable", "disable"])
def test_first_party_cannot_be_toggled(run, plugins, sub: str):
    r = run("plugin", sub, "alpha", env=plugins).assert_rc(1)
    assert "第一方插件" in r.out + r.err, r


def test_enable_writes_list_and_renders(run, box: Sandbox, plugins):
    run("plugin", "enable", "gamma", env=plugins).assert_rc(0)
    conf = box.config / "omakase" / "plugins.conf"
    assert "enabled=gamma" in conf.read_text()
    polybar = (box.config / "omakase" / "polybar" / "plugins.ini").read_text()
    assert polybar.startswith("; generated by omakase"), polybar[:80]


def test_first_party_stays_out_of_merged_output(run, box: Sandbox, plugins):
    user_barp = pathlib.Path(plugins["PLUGINS_USER_DIR"]) / "other-dir"
    (user_barp / "polybar.ini").write_text("[module/user-barp]\ntype = custom/text\n")
    (user_barp / "bindings.sxhkd").write_text("super + u\n\ttrue\n")
    run("plugin", "enable", "barp", env=plugins).assert_rc(0)
    run("plugin", "assemble", env=plugins).assert_rc(0)
    polybar = (box.config / "omakase" / "polybar" / "plugins.ini").read_text()
    assert "alpha" not in polybar
    assert "[module/barp]" not in polybar and "[module/user-barp]" in polybar
    sxhkd = (box.config / "omakase" / "hooks" / "plugins.sxhkd").read_text()
    assert "super + u" in sxhkd


def test_enable_third_party_injects_sections(run, box: Sandbox, plugins):
    run("plugin", "enable", "delta", env=plugins).assert_rc(0)
    polybar = (box.config / "omakase" / "polybar" / "plugins.ini").read_text()
    sxhkd = (box.config / "omakase" / "hooks" / "plugins.sxhkd").read_text()
    assert "[module/delta]" in polybar
    assert "; omakase plugin: delta" in polybar
    assert "super + y" in sxhkd
    assert "# omakase plugin: delta" in sxhkd


def test_disable_removes_sections(run, box: Sandbox, plugins):
    run("plugin", "enable", "delta", env=plugins).assert_rc(0)
    run("plugin", "disable", "delta", env=plugins).assert_rc(0)
    polybar = (box.config / "omakase" / "polybar" / "plugins.ini").read_text()
    assert "[module/delta]" not in polybar


def test_render_is_transactional(run, box: Sandbox, plugins):
    """polybar.ini 存在但读不出来时，渲染必须失败且旧产物原样保留。"""
    run("plugin", "enable", "delta", env=plugins).assert_rc(0)
    out = box.config / "omakase" / "polybar" / "plugins.ini"
    before = out.read_text()
    ini = box.root / "user-plugins" / "delta" / "polybar.ini"
    ini.chmod(0o000)
    try:
        run("plugin", "assemble", env=plugins).assert_rc(1)
        assert out.read_text() == before
        leftovers = list(out.parent.glob("plugins.ini.new.*"))
        assert leftovers == [], leftovers
    finally:
        ini.chmod(0o644)


def test_run_forwards_arguments(run, plugins):
    r = run("plugin", "run", "alpha", "hello", "world", env=plugins).assert_rc(0)
    assert r.out.strip() == "hello world", r


def test_run_requires_enabled_third_party(run, plugins):
    run("plugin", "run", "gamma", env=plugins).assert_rc(1)
    run("plugin", "enable", "gamma", env=plugins).assert_rc(0)
    run("plugin", "run", "gamma", "ok", env=plugins).assert_rc(0)


def test_run_refuses_blocked_first_party(run, plugins):
    run("plugin", "run", "beta", env=plugins).assert_rc(1)


def test_menu_lists_first_party_always(run, plugins):
    menu = listed_rows(run("plugin", "menu", env=plugins).out)
    assert "menup" in menu, menu
    assert "fieldy" in menu, menu
    assert "delta" not in menu, "第三方未启用不该出现在菜单里"


def test_menu_adds_enabled_third_party(run, plugins):
    run("plugin", "enable", "delta", env=plugins).assert_rc(0)
    menu = listed_rows(run("plugin", "menu", env=plugins).out)
    assert menu["delta"] == "第三方项", menu


def test_menu_page_query_uses_placement_order(run, plugins):
    repo = pathlib.Path(plugins["PLUGINS_REPO_DIR"])
    (repo / "menu.conf").write_text("menup|devices\nfieldy|system\n")
    r = run("plugin", "menu", "--page", "devices", env=plugins).assert_rc(0)
    assert r.out_lines == ["menup\t插件菜单"], r.out
    r = run("plugin", "menu", "--page", "system", env=plugins).assert_rc(0)
    assert r.out_lines == ["fieldy\t字段菜单"], r.out


def test_menu_unplaced_query(run, plugins):
    repo = pathlib.Path(plugins["PLUGINS_REPO_DIR"])
    (repo / "menu.conf").write_text("menup|devices\nfieldy|system\n")
    assert run("plugin", "menu", "--unplaced", env=plugins).assert_rc(0).out == ""
    run("plugin", "enable", "delta", env=plugins).assert_rc(0)
    assert run("plugin", "menu", "--unplaced", env=plugins).out_lines == ["delta\t第三方项"]


def test_bundled_menu_plugins_are_all_placed(run):
    r = run("plugin", "menu", "--unplaced").assert_rc(0)
    assert r.out == "", r.out


def test_paths_lists_first_party_only(run, plugins):
    """安装器只链仓库第一方键位；第三方和启用的用户覆盖都不改变静态链接。"""
    repo_alpha = pathlib.Path(plugins["PLUGINS_REPO_DIR"]) / "alpha"
    (repo_alpha / "bindings.sxhkd").write_text("super + x\n\ttrue\n")
    user_barp = pathlib.Path(plugins["PLUGINS_USER_DIR"]) / "other-dir"
    (user_barp / "bindings.sxhkd").write_text("super + u\n\ttrue\n")
    stray = pathlib.Path(plugins["PLUGINS_REPO_DIR"]) / "stray"
    stray.mkdir()
    (stray / "bindings.sxhkd").write_text("super + z\n\ttrue\n")
    run("plugin", "enable", "delta", env=plugins).assert_rc(0)
    run("plugin", "enable", "barp", env=plugins).assert_rc(0)
    out = run("plugin", "paths", "bindings.sxhkd", env=plugins).assert_rc(0).out
    assert "alpha" in out and "delta" not in out and "other-dir" not in out, out
    assert "stray" not in out, out


def test_paths_without_filename_is_usage_error(run, plugins):
    run("plugin", "paths", env=plugins).assert_rc(1)


def test_alias_takes_over_command_when_enabled(run, plugins):
    notifier = box_plugin(plugins, "notifyplug", extra="alias=notify volume")
    del notifier  # 目录已由 helper 建好
    run("plugin", "enable", "notifyplug", env=plugins).assert_rc(0)
    r = run("notify", "hello", env={**plugins, "DISPLAY": ""}).assert_rc(0)
    assert r.out.strip() == "hello", r


def listed_rows(text: str) -> dict[str, str]:
    rows = {}
    for line in text.splitlines():
        if "\t" in line:
            pid, label = line.split("\t", 1)
            rows[pid] = label
    return rows


def box_plugin(plugins, pid: str, *, extra: str = ""):
    """在插件的用户目录里再补一个插件（夹具已把路径放进 env）。"""
    from pathlib import Path

    directory = Path(plugins["PLUGINS_USER_DIR"]) / pid
    directory.mkdir(exist_ok=True)
    (directory / "plugin.conf").write_text(f"id={pid}\nname={pid}\n{extra}\nbin=impl\n")
    impl = directory / "impl"
    impl.write_text("#!/usr/bin/env bash\nprintf '%s\\n' \"$*\"\n")
    impl.chmod(0o755)
    return directory


def test_depends_blocks_without_preventing_enable_or_cascading_disable(run, plugins, box: Sandbox):
    box_plugin(plugins, "dep")
    box_plugin(plugins, "app", extra="depends=dep")
    run("plugin", "enable", "dep", env=plugins).assert_rc(0)
    run("plugin", "enable", "app", env=plugins).assert_rc(0)
    rows = listed(run, plugins)
    assert rows["app"][0] == "enabled", rows["app"]

    run("plugin", "disable", "dep", env=plugins).assert_rc(0)
    rows = listed(run, plugins)
    assert rows["dep"][0] == "disabled", rows["dep"]
    assert rows["app"][0] == "blocked", rows["app"]
    assert "dep" in " ".join(rows["app"]), rows["app"]
    info = run("plugin", "info", "app", env=plugins).assert_rc(0).out
    assert "插件依赖" in info and "dep" in info, info


def test_missing_plugin_dependency_still_allows_enable(run, plugins):
    box_plugin(plugins, "orphan", extra="depends=no-such-plugin")
    run("plugin", "enable", "orphan", env=plugins).assert_rc(0)
    rows = listed(run, plugins)
    assert rows["orphan"][0] == "blocked", rows["orphan"]
