"""模板的可移植性与静态约定：不写死别人的机器、全部可渲染、字体与圆角来源统一。

这些用例读的是仓库里的模板本身（它们是输入，不是产物），渲染矩阵在沙盒里跑。
"""

from __future__ import annotations

import re
import shutil

import pytest

from support.omakase import REPO_ROOT, Sandbox

THEMES = REPO_ROOT / "themes"
TEMPLATES = THEMES / "templates"


def sandbox_themes(box: Sandbox) -> dict[str, str]:
    """模板要被渲染进沙盒；复制一份以免用例里加/改模板时污染仓库。"""
    root = box.home / "themes"
    shutil.copytree(THEMES, root)
    return {
        "OMAKASE_THEMES_DIR": str(root),
        "RENDER_CONF_FILE": str(root / "render.conf"),
        "OMAKASE_THEME_INPUTS_READY": "1",
        "OMAKASE_THEME_FONT_FAMILY": "sans",
        "OMAKASE_THEME_FONT_SIZE": "12",
        "OMAKASE_THEME_FONT_ICON": "Hack Nerd Font Mono",
    }


def test_bspwm_template_does_not_depend_on_caller_state():
    tpl = (TEMPLATES / "bspwm.sh.tpl").read_text()
    assert "_c " not in tpl, "模板不能依赖调用方的 _c 函数"
    assert "bspc config normal_border_color" in tpl


def test_btop_is_theme_only():
    """btop 退出时会回写整份配置，抹掉生成标记，所以只给它主题文件。"""
    assert not (TEMPLATES / "btop.conf.tpl").exists()
    assert (TEMPLATES / "btop.theme.tpl").is_file()


def test_rofi_base_provides_navigation_keys():
    base = (TEMPLATES / "rofi" / "base.rasi.tpl").read_text()
    assert 'kb-cancel: "Escape,Control+g,Control+bracketleft,Left"' in base
    assert 'kb-accept-entry: "Control+j,Control+m,Return,KP_Enter,Right"' in base


def _kb_cancel(text: str) -> str:
    line = next(line for line in text.splitlines() if "kb-cancel:" in line)
    return line.split(":", 1)[1].strip().strip('";')


def test_rofi_menu_templates_map_escape_to_exit_all():
    base_cancel = _kb_cancel((TEMPLATES / "rofi" / "base.rasi.tpl").read_text())
    for name in ("menu.rasi.tpl", "preview.rasi.tpl", "viewer.rasi.tpl"):
        text = (TEMPLATES / "rofi" / name).read_text()
        assert 'kb-custom-1: "Escape"' in text, name
        cancel = _kb_cancel(text)
        assert "Escape" not in cancel, (name, cancel)
        if name != "viewer.rasi.tpl":
            assert cancel == base_cancel.replace("Escape,", ""), (name, cancel)


def test_rofi_menu_templates_accept_on_single_click():
    for name in ("menu.rasi.tpl", "preview.rasi.tpl"):
        text = (TEMPLATES / "rofi" / name).read_text()
        assert "hover-select: true;" in text, name
        assert 'me-select-entry: "";' in text, name
        assert 'me-accept-entry: "MousePrimary";' in text, name


def test_rofi_templates_import_base():
    others = [p for p in (TEMPLATES / "rofi").glob("*.rasi.tpl") if p.name != "base.rasi.tpl"]
    assert others, "没找到除 base 之外的 rofi 模板"
    missing = [p.name for p in others if '@import "omakase-base"' not in p.read_text()]
    assert not missing, missing


def test_rofi_menu_uses_tab_stops_for_keys_columns():
    """快捷键页靠 element-text 的 tab-stops 对齐 TSV，不依赖字体或宽度补空格。"""
    text = (TEMPLATES / "rofi" / "menu.rasi.tpl").read_text()
    assert "tab-stops:" in text
    assert "[ 280px, 520px, 960px ]" in text


def test_plugin_templates_import_base():
    missing = []
    for path in (REPO_ROOT / "plugins").glob("*/*.rasi.tpl"):
        if '@import "omakase-base"' not in path.read_text():
            missing.append(str(path.relative_to(REPO_ROOT)))
    assert not missing, missing


def render_matrix(sh, box: Sandbox, themes: list[str]) -> str:
    """把给定主题 × 全部模板渲染一遍，返回失败行（空 = 全过）。"""
    env = sandbox_themes(box)
    root = box.home / "themes"
    names = " ".join(themes)
    code = f"""source "$OMAKASE_HOME/themes/render.sh"
for name in {names}; do
  theme="$OMAKASE_THEMES_DIR/colors/$name"
  for tpl in "$OMAKASE_THEMES_DIR"/templates/*.tpl "$OMAKASE_THEMES_DIR"/templates/*/*.tpl \
    "$OMAKASE_HOME"/plugins/*/*.tpl; do
    [ -f "$tpl" ] || continue
    render_file "$theme/colors.toml" "$tpl" "{root}/out/$name-$(basename "$tpl")" \
      > /dev/null 2>&1 || printf 'FAIL %s %s\\n' "$name" "$tpl"
  done
done
"""
    return sh(code, env=env).assert_rc(0).out.strip()


# 默认只跑一套主题：十套主题的键集必须一致（下面那条纯 python 用例锁住），
# 所以渲染矩阵只需要验证「模板没有引用不存在的键」。全量矩阵留给 -m slow。
REPRESENTATIVE = ["nord"]


def test_every_theme_defines_the_same_keys():
    """主题之间只该有颜色差异：键集不一致会让渲染静默留下 {{ key }}。"""
    themes = {}
    for path in sorted((THEMES / "colors").glob("*/colors.toml")):
        themes[path.parent.name] = {
            m.group(1) for m in re.finditer(r"^\s*([A-Za-z0-9_]+)\s*=", path.read_text(), re.M)
        }
    assert len(themes) >= 8, themes.keys()
    base_name, base = next(iter(themes.items()))
    odd = {name: sorted(base ^ keys) for name, keys in themes.items() if keys != base}
    assert not odd, f"与 {base_name} 键集不同：{odd}"


def test_every_template_renders_with_representative_themes(sh, box: Sandbox):
    failures = render_matrix(sh, box, REPRESENTATIVE)
    assert failures == "", failures


@pytest.mark.slow
def test_every_theme_renders_every_template(sh, box: Sandbox):
    """十套主题 × 全部模板，发版前跑一次就够（`-m slow`）。"""
    themes = sorted(p.name for p in (THEMES / "colors").iterdir() if p.is_dir())
    assert len(themes) >= 8, themes
    failures = render_matrix(sh, box, themes)
    assert failures == "", failures


def test_rendered_bspwm_fragment_is_valid_shell(sh, box: Sandbox):
    env = sandbox_themes(box)
    root = box.home / "themes"
    out = box.home / "colors.sh"
    code = (
        'source "$OMAKASE_HOME/themes/render.sh"\n'
        f'render_file "{root}/colors/nord/colors.toml" "{root}/templates/bspwm.sh.tpl" "{out}"'
    )
    sh(code, env=env).assert_rc(0)
    assert "bspc config focused_border_color" in out.read_text()
    import subprocess

    assert subprocess.run(["bash", "-n", str(out)]).returncode == 0


def test_font_comes_from_config_and_radius_is_constant(sh, box: Sandbox):
    env = sandbox_themes(box)
    env.update({"OMAKASE_THEME_FONT_FAMILY": "TestFont", "OMAKASE_THEME_FONT_SIZE": "14"})
    root = box.home / "themes"
    box.write_conf("ui_font_family=TestFont\nui_font_size=14\n")
    base = box.home / "base.rasi"
    menu = box.home / "menu.rasi"
    code = (
        'source "$OMAKASE_HOME/themes/render.sh"\n'
        f'render_file "{root}/colors/nord/colors.toml" "{root}/templates/rofi/base.rasi.tpl" "{base}"\n'
        f'render_file "{root}/colors/nord/colors.toml" "{root}/templates/rofi/menu.rasi.tpl" "{menu}"'
    )
    sh(code, env=env).assert_rc(0)
    assert 'font: "TestFont 14"' in base.read_text()
    text = menu.read_text()
    assert "border-radius: 10px" in text, "圆角是常量"
    assert "border-radius: 7px" not in text, "配置里的 corner_radius 不该生效"
    assert 'font: "' not in text, "子模板不重复写 font，继承 base"


@pytest.mark.parametrize(
    "rel,needles",
    [
        (
            "plugins/polybar.ini",
            [
                "omakase/polybar/plugins.ini",
                "plugins/launcher/polybar.ini",
                "plugins/powermenu/polybar.ini",
                "plugins/calendar/polybar.ini",
            ],
        ),
        ("plugins/powermenu/polybar.ini", ["[module/powermenu]", "omakase plugin run powermenu"]),
        ("plugins/calendar/polybar.ini", ["[module/date]", "${colors.magenta}"]),
    ],
)
def test_polybar_module_declarations(rel: str, needles: list[str]):
    text = (REPO_ROOT / rel).read_text()
    missing = [n for n in needles if n not in text]
    assert not missing, f"{rel} 缺 {missing}"
