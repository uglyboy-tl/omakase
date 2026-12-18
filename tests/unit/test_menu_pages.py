"""menu/pages.sh 页面表：页名/标签解析与根/系统分组。"""

from __future__ import annotations

PRELUDE = 'source "$OMAKASE_HOME/menu/pages.sh"\n'


def test_page_name_lookup_by_key_and_label(sh):
    r = sh(
        f'{PRELUDE}printf "%s|" "$(menu_page_name theme)" "$(menu_page_name 主题)" "$(menu_page_name doctor)"'
    ).assert_rc(0)
    assert r.out == "theme|theme|doctor|", r.out


def test_unknown_page_name_fails(sh):
    r = sh(f"{PRELUDE}menu_page_name nope").assert_rc(1)
    assert r.out == "", r.out


def test_page_groups_are_derived_from_table(sh):
    r = sh(
        f'{PRELUDE}printf "%s\\n" "${{MENU_ROOT_LABELS[@]}}" "---"; menu_group_children appearance; echo ---; menu_group_children system'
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
    assert system.splitlines() == ["keys\t快捷键", "doctor\t体检"], system


def test_plugin_placements_are_declared_in_pages(sh):
    r = sh(
        f"{PRELUDE}menu_plugin_ids_for devices; echo ---; menu_plugin_ids_for system; echo ---; menu_plugin_placed default-apps && echo yes"
    ).assert_rc(0)
    devices, rest = r.out.split("---\n", 1)
    system, placed = rest.split("---\n", 1)
    assert devices.splitlines() == ["wifi", "bluetooth", "audio-output"], devices
    assert system.splitlines() == ["default-apps"], system
    assert placed.strip() == "yes", placed


def test_page_config_items_are_declared_in_pages(sh):
    r = sh(
        f'{PRELUDE}menu_items_begin\nmenu_items_add_config system\nprintf "%s\\n" "${{MENU_ITEM_KEYS[@]}}" "---" "${{MENU_ITEM_LABELS[@]}}"'
    ).assert_rc(0)
    keys, labels = r.out.split("---\n", 1)
    assert set(keys.splitlines()) == {
        "config:screenshot_tool",
        "config:osd",
        "config:locker_command",
        "config:wallpaper_command",
    }, keys
    assert set(labels.splitlines()) == {"截图后端", "OSD 后端", "锁屏后端", "壁纸后端"}, labels


def test_every_bundled_menu_plugin_is_placed(sh, repo):
    ids = sorted(
        conf.parent.name
        for conf in (repo / "plugins").glob("*/plugin.conf")
        if any(line.startswith("menu_label=") for line in conf.read_text().splitlines())
    )
    assert ids
    r = sh(
        f'{PRELUDE}for id in {" ".join(ids)}; do menu_plugin_placed "$id" || printf "%s\\n" "$id"; done'
    ).assert_rc(0)
    assert r.out == "", r.out
