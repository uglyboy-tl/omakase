"""仓库数据契约：插件/主题/渲染声明本身也得合法，不能只等运行时报错。"""

from __future__ import annotations

import re
import shlex

from support.omakase import REPO_ROOT

PLUGINS = REPO_ROOT / "plugins"
THEMES = REPO_ROOT / "themes"
LIB = REPO_ROOT / "lib"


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


# lib/sys 的 import 白名单：只允许 core/、config/、sys/ 与核心日志 log。
# sys-* 内部命令例外显式列出。
SYS_IMPORT_EXCEPTIONS = {
    "lib/sys/session.sh": {"plugin/toggle", "ui-wallpaper"},
}


def test_sys_modules_import_whitelist():
    problems = []
    for path in sorted((LIB / "sys").glob("*.sh")):
        rel = str(path.relative_to(REPO_ROOT))
        allowed_extra = SYS_IMPORT_EXCEPTIONS.get(rel, set())
        for lineno, raw in enumerate(path.read_text().splitlines(), 1):
            line = raw.strip().split("||")[0].split("&&")[0].split(";")[0]
            if not line.startswith("import "):
                continue
            for token in line[len("import ") :].replace("'", "").replace('"', "").split():
                if "$" in token:
                    continue
                if token.startswith(("core/", "config/", "sys/")) or token == "log":
                    continue
                if token in allowed_extra:
                    continue
                problems.append(f"{rel}:{lineno}: import {token}")
    assert not problems, "\n".join(problems)


# 非基线外部命令：非 sys 层不得直接调用（基线见 docs/architecture.md 的依赖原则）。
EXTERNAL_COMMANDS = (
    "fc-list",
    "fc-match",
    "fc-cache",
    "magick",
    "convert",
    "identify",
    "rofi",
    "fzf",
    "tmux",
    "xdotool",
    "xrandr",
    "bspc",
    "notify-send",
    "dunstify",
    "xprop",
    "xset",
    "xrdb",
    "xclip",
    "feh",
    "nmcli",
    "bluetoothctl",
    "sxhkd",
    "bspwm",
    "picom",
    "gammastep",
    "redshift",
    "brightnessctl",
    "xinput",
    "pactl",
    "wpctl",
    "amixer",
    "scrot",
    "maim",
    "grim",
    "ddcutil",
    "polybar-msg",
    "loginctl",
    "dbus-send",
)
# 明确例外：ui-popup 的可选定位探测（architecture.md 依赖原则已列）；
# fzf 后端预览的 ImageMagick/tmux/file 探测（architecture.md 依赖原则例外）。
EXTERNAL_COMMAND_EXEMPT_FILES = {
    "lib/ui-popup.sh",
    "menu/backends/fzf/image_preview.py",
    "menu/backends/fzf/image_cache.py",
}


_COMMAND_PATTERN = re.compile(
    r"(?:^|[|;&()]|\$\(|\b(?:if|then|else|elif|do|exec)\s+)\s*("
    + "|".join(EXTERNAL_COMMANDS)
    + r")(?![A-Za-z0-9_.-])"
)


def _direct_external_calls(text: str) -> list[str]:
    """按命令位置识别直接调用：文案、引号内字符串、`command -v` 探针不算。"""
    calls = []
    for raw in text.splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        for m in _COMMAND_PATTERN.finditer(line):
            calls.append(m.group(1))
    return calls


def test_no_direct_external_commands_outside_sys():
    problems = []
    roots = [
        *sorted(LIB.glob("*.sh")),
        *sorted((LIB / "api").glob("*.sh")),
        *sorted((LIB / "plugin").glob("*.sh")),
        *sorted((LIB / "theme").glob("*.sh")),
        *sorted((LIB / "config").glob("*.sh")),
        *sorted((REPO_ROOT / "menu" / "backends").rglob("*.py")),
    ]
    for path in roots:
        rel = str(path.relative_to(REPO_ROOT))
        if rel in EXTERNAL_COMMAND_EXEMPT_FILES:
            continue
        for lineno, raw in enumerate(path.read_text().splitlines(), 1):
            for call in _direct_external_calls(raw):
                problems.append(f"{rel}:{lineno}: 直接调用 {call}")
    assert not problems, "\n".join(problems)


def test_external_command_guard_command_positions():
    assert _direct_external_calls("rofi -dmenu -p 选择") == ["rofi"]
    assert _direct_external_calls("x | magick a b") == ["magick"]
    assert _direct_external_calls("y=$(fc-list)") == ["fc-list"]
    assert _direct_external_calls("if xprop -root _NET_ACTIVE_WINDOW; then :; fi") == ["xprop"]
    assert _direct_external_calls('printf "xprop"') == []
    assert _direct_external_calls("command -v rofi >/dev/null") == []
    assert _direct_external_calls("echo 'sxhkd 重载失败'") == []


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
