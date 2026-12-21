"""仓库数据契约：插件/主题/渲染/依赖声明本身也得合法，不能只等运行时报错。"""

from __future__ import annotations

import re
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
        'source "$OMAKASE_HOME/lib/plugin/cli.sh"\n'
        "import plugin/query plugin/validate doctor/plugin\n"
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


def test_menu_render_conf_is_well_formed():
    conf = REPO_ROOT / "menu" / "render.conf"
    menu = REPO_ROOT / "menu"
    rows = _render_conf_rows(conf)
    assert rows
    for no, (app, template, out, _reload, marker) in rows:
        assert app and template and out, f"{conf}:{no} 有空字段"
        assert not template.startswith("/") and ".." not in template.split("/"), template
        assert (menu / template).is_file(), f"{conf}:{no} 模板不存在：{template}"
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


# 外围目录依赖硬规则：只允许同组件子树、lib/core/ 与 omakase 命令。
BOUNDARY_COMPONENTS = ("menu", "plugins", "services", "themes")


def _script_files(component: str):
    root = REPO_ROOT / component
    for path in sorted(root.rglob("*")):
        if not path.is_file():
            continue
        head = path.read_bytes()[:80]
        if not head.startswith(b"#!"):
            continue
        if b"python" not in head and b"sh" not in head:
            continue
        yield path


def test_components_only_call_omakase_or_lib_core():
    assert (REPO_ROOT / "lib" / "core" / "import.sh").is_file()
    problems = []
    path_re = re.compile(r"(?<![/A-Za-z0-9._-])((?:lib|menu|themes|plugins|services)/[^\s\"')]*)")
    rel_re = re.compile(r"(?:\.\./)+(lib|menu|themes|plugins|services)/[^\s\"')]*")
    home_re = re.compile(r"\$OMAKASE_HOME/(lib|menu|themes|plugins|services)(?:/[^\s\"')]*)?")
    import_re = re.compile(r"^\s*import\s+(.+)$")
    for component in BOUNDARY_COMPONENTS:
        allowed_targets = {component, "lib/core"}
        for path in _script_files(component):
            lines = path.read_text(errors="replace").splitlines()
            first = lines[0] if lines else ""
            shell = "python" not in first
            for lineno, raw in enumerate(lines, 1):
                line = raw.strip()
                if not line or line.startswith("#"):
                    continue
                if shell:
                    m = import_re.match(line)
                    if m:
                        for token in m.group(1).split():
                            if not token.startswith("core/"):
                                problems.append(
                                    f"{path.relative_to(REPO_ROOT)}:{lineno}: import {token}"
                                )
                for m in home_re.finditer(line):
                    text = m.group(0)
                    target = m.group(1)
                    if target not in allowed_targets or (
                        target == "lib" and not text.startswith("$OMAKASE_HOME/lib/core/")
                    ):
                        problems.append(f"{path.relative_to(REPO_ROOT)}:{lineno}: {text}")
                for m in rel_re.finditer(line):
                    text = m.group(0)
                    target = m.group(1)
                    if target == "lib" and "lib/core/" in text:
                        continue
                    if target not in allowed_targets:
                        problems.append(f"{path.relative_to(REPO_ROOT)}:{lineno}: {text}")
                if shell or path.suffix == ".py":
                    for m in path_re.finditer(line):
                        token = m.group(1)
                        if token.startswith("lib/core/"):
                            continue
                        if token.split("/", 1)[0] in allowed_targets:
                            continue
                        problems.append(f"{path.relative_to(REPO_ROOT)}:{lineno}: {token}")
                if component == "menu" and shell:
                    for token in (
                        "plugins.conf",
                        "plugin.conf",
                        "plugins/menu.conf",
                        "colors.toml",
                    ):
                        if token in line:
                            problems.append(
                                f"{path.relative_to(REPO_ROOT)}:{lineno}: 直接读 {token}"
                            )
    assert not problems, "\n".join(problems)


def test_services_units_only_exec_omakase():
    units = sorted((REPO_ROOT / "services").rglob("*.service"))
    assert units
    for unit in units:
        for lineno, raw in enumerate(unit.read_text().splitlines(), 1):
            line = raw.strip()
            if not line or line.startswith("#"):
                continue
            assert "$OMAKASE_HOME" not in line, f"{unit}:{lineno} 引用仓库根"
            if not line.startswith(
                ("ExecStart=", "ExecStartPre=", "ExecStartPost=", "ExecCondition=")
            ):
                continue
            cmd = line.split("=", 1)[1].lstrip("-")
            assert cmd.startswith("%h/.local/bin/omakase "), (
                f"{unit}:{lineno} 不是 omakase 命令：{cmd}"
            )


def test_plugin_and_wallpaper_do_not_import_requires():
    files = sorted((LIB / "plugin").glob("*.sh")) + [LIB / "sys" / "wallpaper.sh"]
    bad = [
        str(path.relative_to(REPO_ROOT))
        for path in files
        if "import requires" in path.read_text() or "requires_spec_present" in path.read_text()
    ]
    assert not bad, bad
