"""仓库数据契约：插件/主题/渲染/依赖声明本身也得合法，不能只等运行时报错。"""

from __future__ import annotations

import shlex

from support.omakase import REPO_ROOT

PLUGINS = REPO_ROOT / "plugins"
THEMES = REPO_ROOT / "themes"
LIB = REPO_ROOT / "lib"


def test_all_requires_descriptors_validate(sh):
    files = sorted(LIB.rglob("*requires.conf"))
    assert files, "lib 下没有 requires 描述文件"
    code = "import requires\n"
    for path in files:
        code += f"requires_validate_file {shlex.quote(str(path))} || exit 1\n"
    sh(code).assert_rc(0)


def test_first_party_plugins_validate(sh, box):
    plugin_dirs = sorted(p for p in PLUGINS.iterdir() if p.is_dir())
    assert plugin_dirs, "plugins 下没有插件目录"
    user_dir = box.root / "empty-user-plugins"
    user_dir.mkdir()
    env = {"PLUGINS_REPO_DIR": str(PLUGINS), "PLUGINS_USER_DIR": str(user_dir)}
    prelude = (
        'source "$OMAKASE_HOME/lib/plugin.sh"\n'
        "import plugin/query.sh plugin/validate doctor/plugin\n"
    )
    ids = " ".join(shlex.quote(p.name) for p in plugin_dirs)
    code = (
        prelude
        + f"""for id in {ids}; do
  if ! out="$(plugin_validate "$id")"; then
    printf '%s\\t%s\\n' "$id" "$out"
    exit 1
  fi
done
"""
    )
    sh(code, env=env).assert_rc(0)


def _render_conf_rows(path):
    rows = []
    for no, line in enumerate(path.read_text().splitlines(), 1):
        text = line.strip()
        if not text or text.startswith("#"):
            continue
        parts = text.split("|")
        assert len(parts) == 5, f"{path}:{no} 不是 5 列：{text}"
        rows.append((no, parts))
    return rows


def test_theme_render_conf_is_well_formed():
    conf = THEMES / "render.conf"
    rows = _render_conf_rows(conf)
    assert rows
    for no, (app, template, out, _reload, marker) in rows:
        assert app and template and out, f"{conf}:{no} 有空字段"
        assert not template.startswith("/") and ".." not in template.split("/"), template
        assert (THEMES / "templates" / template).is_file(), f"{conf}:{no} 模板不存在：{template}"
        if out.startswith("data:"):
            assert len(out) > len("data:")
        else:
            assert not out.startswith("/") and ".." not in out.split("/"), out
        assert marker in ("", "always"), f"{conf}:{no} 标记非法：{marker}"


def test_plugin_render_confs_are_well_formed():
    confs = sorted(PLUGINS.glob("*/render.conf"))
    assert confs
    for conf in confs:
        rows = _render_conf_rows(conf)
        assert rows, f"{conf} 没有渲染声明"
        for no, (app, template, out, _reload, marker) in rows:
            assert app and template and out, f"{conf}:{no} 有空字段"
            assert not template.startswith("/") and ".." not in template.split("/"), template
            assert (conf.parent / template).is_file(), f"{conf}:{no} 模板不存在：{template}"
            if out.startswith("data:"):
                assert len(out) > len("data:")
            else:
                assert not out.startswith("/") and ".." not in out.split("/"), out
            assert marker in ("", "always"), f"{conf}:{no} 标记非法：{marker}"


def test_first_party_plugin_dirs_have_unique_ids():
    ids = []
    for directory in sorted(p for p in PLUGINS.iterdir() if p.is_dir()):
        conf = directory / "plugin.conf"
        assert conf.is_file(), conf
        lines = conf.read_text().splitlines()
        pid = next((line[3:] for line in lines if line.startswith("id=")), "")
        assert pid, f"{conf} 缺 id"
        ids.append(pid)
    assert len(ids) == len(set(ids)), f"第一方插件 id 有重复：{ids}"
