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
        f'{PRELUDE}printf "%s\\n" "${{MENU_ROOT_LABELS[@]}}" "---" "${{MENU_SYSTEM_KEYS[@]}}"'
    ).assert_rc(0)
    root, system = r.out.split("---\n", 1)
    assert root.splitlines() == ["主题", "壁纸", "终端字体", "系统", "关于"], root
    assert system.splitlines() == ["plugins", "toggles", "keys", "doctor"], system
