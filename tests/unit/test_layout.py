"""menu/layout.sh 页面表：页名/标签解析与根/系统分组。"""

from __future__ import annotations

PRELUDE = 'source "$OMAKASE_HOME/menu/layout.sh"\n'


def test_page_name_lookup_by_key_and_label(sh):
    r = sh(
        f'{PRELUDE}printf "%s|" "$(layout_page_name theme)" "$(layout_page_name 主题)" "$(layout_page_name doctor)"'
    ).assert_rc(0)
    assert r.out == "theme|theme|doctor|", r.out


def test_unknown_page_name_fails(sh):
    r = sh(f"{PRELUDE}layout_page_name nope").assert_rc(1)
    assert r.out == "", r.out


def test_page_groups_are_derived_from_table(sh):
    r = sh(
        f'{PRELUDE}printf "%s\\n" "${{MENU_ROOT_LABELS[@]}}" "---"; layout_group_children appearance; echo ---; layout_group_children system'
    ).assert_rc(0)
    root, rest = r.out.split("---\n", 1)
    appearance, system = rest.split("---\n", 1)
    assert root.splitlines() == ["外观", "设备", "系统", "插件", "开关", "关于"], root
    assert appearance.splitlines() == [
        "theme\t主题",
        "wallpaper\t壁纸",
        "interface-font\t界面字体",
        "terminal-font\t终端字体",
    ], appearance
    assert system.splitlines() == ["backends\t后端", "keys\t快捷键", "doctor\t体检"], system


def test_backend_page_is_declared_under_system(sh):
    assert sh(f"{PRELUDE}layout_page_name 后端").assert_rc(0).out == "backends"
    assert sh(f"{PRELUDE}layout_page_name backends").assert_rc(0).out == "backends"
