"""快捷键数据：标签来源（sxhkd 无标签、插件用自身 name）、去重与展示。

sxhkd 配置目录与插件目录都指到沙盒，sxhkd 的键位片段由用例自己写。
"""

from __future__ import annotations

from support.omakase import Sandbox

SXHKDRC = "super + a\n\techo a\n"
EXTRA = "super + b\n\techo b\n"


def make_env(box: Sandbox) -> dict[str, str]:
    sxhkd = box.home / "sxhkd"
    (sxhkd / "conf.d").mkdir(parents=True)
    (sxhkd / "sxhkdrc").write_text(SXHKDRC)
    (sxhkd / "conf.d" / "extra.sxhkd").write_text(EXTRA)
    repo = box.home / "plugins-repo"
    user = box.home / "plugins-user"
    repo.mkdir()
    user.mkdir()
    for pid, name in (("withlabel", "name=带标签\n"), ("nolabel", "")):
        directory = repo / pid
        directory.mkdir()
        (directory / "plugin.conf").write_text(f"id={pid}\n{name}bin=impl\n")
        impl = directory / "impl"
        impl.write_text("#!/bin/sh\nexit 0\n")
        impl.chmod(0o755)
        (directory / "bindings.sxhkd").write_text(f"super + {pid[0]}\n\tomakase plugin run {pid}\n")
    (repo / "list.conf").write_text("withlabel\nnolabel\n")
    return {
        "SXHKD_CONF_DIR": str(sxhkd),
        "PLUGINS_REPO_DIR": str(repo),
        "PLUGINS_USER_DIR": str(user),
    }


def test_sxhkd_conf_files_fills_array_without_subshell(sh, box: Sandbox):
    sxhkd = box.home / "sxhkd"
    (sxhkd / "conf.d").mkdir(parents=True)
    (sxhkd / "sxhkdrc").write_text(SXHKDRC)
    extra = sxhkd / "conf.d" / "extra.sxhkd"
    extra.write_text(EXTRA)
    env = {"SXHKD_CONF_DIR": str(sxhkd)}
    r = sh(
        'import sys-sxhkd\nsxhkd_conf_files > /dev/null\nprintf "%s\\n" "${SXHKD_CONF_FILES[@]}"',
        env=env,
    ).assert_rc(0)
    assert r.out_lines == [str(sxhkd / "sxhkdrc"), str(extra)]


def test_key_files_and_labels(sh, box: Sandbox):
    env = make_env(box)
    r = sh("import ui-keys\n_keys_files", env=env).assert_rc(0)
    lines = set(r.out_lines)
    sxhkd = box.home / "sxhkd"
    repo = box.home / "plugins-repo"
    assert f"{sxhkd / 'sxhkdrc'}\t" in lines
    assert f"{sxhkd / 'conf.d' / 'extra.sxhkd'}\t" in lines
    assert f"{repo / 'withlabel' / 'bindings.sxhkd'}\t带标签" in lines
    assert f"{repo / 'nolabel' / 'bindings.sxhkd'}\t" in lines


def test_key_files_skip_plugin_conf_links(sh, box: Sandbox):
    env = make_env(box)
    sxhkd = box.home / "sxhkd"
    repo = box.home / "plugins-repo"
    link = sxhkd / "conf.d" / "omakase-plugin-withlabel.sxhkd"
    link.symlink_to(repo / "withlabel" / "bindings.sxhkd")
    r = sh("import ui-keys\n_keys_files", env=env).assert_rc(0)
    lines = r.out_lines
    assert sum(1 for line in lines if "withlabel" in line) == 1, lines
    assert not any(line.startswith(str(link)) for line in lines), lines
    assert f"{repo / 'withlabel' / 'bindings.sxhkd'}\t带标签" in lines


def test_rows_use_plugin_name_as_label(sh, box: Sandbox):
    env = make_env(box)
    r = sh("import ui-keys\nKEYS_SHOW_ALL=1 keys_rows", env=env).assert_rc(0)
    rows = [line.split("\t") for line in r.out_lines]
    by_cmd = {row[2]: row for row in rows if len(row) > 2}
    assert by_cmd["omakase plugin run withlabel"][1] == "带标签", rows
    # sxhkd 自己加载的键位默认没有标签，--all 才列出来
    assert any("echo a" in line for line in r.out_lines), r


def test_cli_only_lists_labelled_keys_by_default(run, box: Sandbox):
    env = make_env(box)
    default = run("ui-keys", env=env).assert_rc(0).out_lines
    all_keys = run("ui-keys", "--all", env=env).assert_rc(0).out_lines
    assert not any("echo a" in line for line in default), default
    assert any("echo a" in line for line in all_keys), all_keys
    assert any("带标签" in line for line in default), default


def test_framework_keys_get_chinese_labels(run, box: Sandbox):
    """框架自己的键位说明在 KEYS_LABEL 里，不靠插件。"""
    env = make_env(box)
    sxhkd = box.home / "sxhkd"
    (sxhkd / "sxhkdrc").write_text("super + semicolon\n\tomakase menu\n")
    rows = run("ui-keys", env=env).assert_rc(0).out_lines
    assert "Super + ;\t设置菜单\tomakase menu" in rows, rows
