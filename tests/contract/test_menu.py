"""菜单页面：每个页都能把条目列出来、选中项真的会执行、Esc 能干净退出。

rofi/fzf 的按键本身不在这里测（那需要 pty）：用「假 rofi」把候选行记下来，
再按用例要求「按 Esc」或「选第 N 行」，覆盖 index → 行号 这类最易错的部分。
"""

from __future__ import annotations

import time

import pytest

from support.fakes import fake_rofi
from support.omakase import CLI, Sandbox

PAGES = [
    "appearance",
    "devices",
    "theme",
    "wallpaper",
    "interface-font",
    "system",
    "about",
    "keys",
    "terminal-font",
    "toggles",
    "doctor",
]


@pytest.fixture
def cancel(box: Sandbox):
    """假 rofi：把候选行记下来，然后当作用户按了 Esc。"""
    return fake_rofi(box)


@pytest.fixture
def run(run):
    """这些菜单页用例验证 rofi 路径；生产默认 tui，显式补上 gui（默认值另有用例）。"""

    def _run(*argv, env=None, **kwargs):
        return run(*argv, env={"SELECTOR_UI": "gui", **(env or {})}, **kwargs)

    return _run


def test_menu_defaults_to_tui(run, box: Sandbox, script):
    rows = box.home / "fzf-rows"
    script("fzf", f"cat > {rows}\nexit 1\n")
    run("menu", env={"DISPLAY": ":0", "SELECTOR_UI": ""}).assert_rc(0)
    assert rows.exists()


@pytest.fixture
def pick(box: Sandbox):
    """假 rofi：首次调用选中第 row 行（默认第一行）或包含 match 的行，之后按 Esc。"""

    def _pick(row: int = 0, *, match: str | None = None):
        return fake_rofi(box, pick=match if match is not None else row)

    return _pick


@pytest.mark.parametrize("page", PAGES)
def test_page_lists_items_and_cancels_cleanly(run, box: Sandbox, page: str):
    run("menu", page, env={"DISPLAY": ":0"}).assert_rc(0).assert_no_crash()


def test_font_page_fills_rofi_rows(run, box: Sandbox, script):
    """字体页没有 `--preview all`，图标走逐行 worker：行必须真的进到 rofi，不能是空输入。"""
    script(
        "fc-list",
        'case "$*" in *spacing*) printf "TestMono\t100\nOtherMono\t100\n" ;; *) printf "TestMono\n" ;; esac\n',
    )
    script("fc-match", "printf 'TestMono\\n'\n")
    rows = box.home / "rofi-in"
    script("rofi", f"cat > {rows}\nexit 1\n")
    run("menu", "terminal-font", env={"DISPLAY": ":0", "SELECTOR_UI": "gui"}).assert_rc(0)
    got = rows.read_text() if rows.exists() else ""
    assert "TestMono" in got and "OtherMono" in got, repr(got)


def test_page_gets_gui_option(run, box: Sandbox):
    """`menu keys --gui` 要把 --gui 透传给页脚本：选界面的判断在页的 page_ui_init 里。"""
    run("menu", "keys", "--gui", env={"DISPLAY": ":0"}).assert_rc(0)
    assert [c for c in box.called() if c.startswith("rofi")], box.called()


def test_theme_page_lists_repo_themes(run, box: Sandbox, cancel):
    run("menu", "theme", env={"DISPLAY": ":0"}).assert_rc(0)
    items = cancel.read_text()
    assert "nord" in items and "gruvbox" in items, items


def test_wallpaper_page_lists_styles(run, box: Sandbox, cancel):
    styles = box.home / "walls"
    for name in ("aurora", "evening"):
        (styles / name).mkdir(parents=True)
        (styles / name / "12.jpg").write_text("x")
    env = {"DISPLAY": ":0", "WALLPAPER_DIR": str(styles)}
    run("menu", "wallpaper", env=env).assert_rc(0)
    items = cancel.read_text()
    assert "aurora" in items and "evening" in items, items


def test_wallpaper_page_keeps_styles_without_preview(run, box: Sandbox, cancel):
    """运行前不查图片：没有任何图的目录也留在列表里（只是没缩略图），不能掉行。"""
    walls = box.home / "walls"
    (walls / "withimg").mkdir(parents=True)
    (walls / "withimg" / "12.jpg").write_text("x")
    (walls / "nohour").mkdir()
    env = {"DISPLAY": ":0", "WALLPAPER_DIR": str(walls)}
    run("menu", "wallpaper", env=env).assert_rc(0)
    items = cancel.read_text()
    assert "withimg" in items and "nohour" in items, repr(items)


def test_plugins_page_empty_does_not_hang(run, box: Sandbox, cancel):
    """插件页一个 menu_label 都没有时只提示，不弹空窗。"""
    empty = box.home / "no-plugins"
    empty.mkdir()
    env = {
        "DISPLAY": ":0",
        "PLUGINS_REPO_DIR": str(empty),
        "PLUGINS_USER_DIR": str(empty),
    }
    r = run("menu", "plugins", env=env).assert_rc(2)
    # gui 后端会把 stderr 收进菜单日志，所以两处都看
    assert "没有任何可选项" in r.err + box.logs_text(), r


def seed_toggle_plugin(box: Sandbox) -> dict[str, str]:
    user = box.root / "plugins-user"
    plugin = user / "demo"
    plugin.mkdir(parents=True)
    (plugin / "plugin.conf").write_text("id=demo\nname=演示\n")
    (plugin / "toggle").write_text(
        '#!/usr/bin/env bash\ncase "${1:-}" in requires) exit 0 ;; 0|1) exit 0 ;; esac\n'
    )
    (plugin / "toggle").chmod(0o755)
    conf = box.config / "omakase" / "plugins.conf"
    conf.parent.mkdir(parents=True, exist_ok=True)
    conf.write_text("enabled=demo\n")
    empty_repo = box.root / "plugins-repo"
    empty_repo.mkdir()
    return {
        "DISPLAY": ":0",
        "PLUGINS_USER_DIR": str(user),
        "PLUGINS_REPO_DIR": str(empty_repo),
    }


def test_toggles_page_lists_plugin_toggles(run, box: Sandbox, cancel):
    env = seed_toggle_plugin(box)
    run("menu", "toggles", env=env).assert_rc(0)
    items = cancel.read_text()
    assert any(line == "演示\t\t\t关" for line in items.splitlines()), items


def test_keys_page_shows_framework_labels(run, box: Sandbox, cancel):
    sxhkd = box.home / "sxhkd"
    sxhkd.mkdir()
    (sxhkd / "sxhkdrc").write_text("super + semicolon\n\tomakase menu --gui\n")
    env = {"DISPLAY": ":0", "SXHKD_CONF_DIR": str(sxhkd)}
    run("menu", "keys", env=env).assert_rc(0)
    assert "设置菜单" in cancel.read_text()


def test_keys_page_gui_passes_raw_tsv_to_rofi(run, box: Sandbox, cancel):
    """GUI 的列对齐交给 rofi 主题 tab-stops：候选行保持 TAB 分隔的原样 TSV。"""
    sxhkd = box.home / "sxhkd"
    sxhkd.mkdir()
    (sxhkd / "sxhkdrc").write_text("super + semicolon\n\tomakase menu --gui\n")
    env = {"DISPLAY": ":0", "SELECTOR_UI": "gui", "SXHKD_CONF_DIR": str(sxhkd)}
    run("menu", "keys", env=env).assert_rc(0)
    assert "Super + ;\t设置菜单\tomakase menu --gui" in cancel.read_text()


def test_keys_page_gui_rejects_custom_input(run, box: Sandbox):
    """rofi 允许输入候选外的自定义行：快捷键页只能执行候选里的命令。"""
    sxhkd = box.home / "sxhkd"
    sxhkd.mkdir()
    (sxhkd / "sxhkdrc").write_text("super + semicolon\n\tomakase menu --gui\n")
    marker = box.home / "custom-ran"
    fake_rofi(box, answers=[f"touch {marker}"])
    env = {"DISPLAY": ":0", "SELECTOR_UI": "gui", "SXHKD_CONF_DIR": str(sxhkd)}
    run("menu", "keys", env=env).assert_rc(0)
    time.sleep(0.2)
    assert not marker.exists(), "自定义输入被当成命令执行了"


def test_keys_page_tui_passes_aligned_rows_to_fzf(run, box: Sandbox, script):
    """终端不认 rofi 的 tab-stops：TUI 候选行仍需按显示宽度补空格。"""
    sxhkd = box.home / "sxhkd"
    sxhkd.mkdir()
    (sxhkd / "sxhkdrc").write_text("super + semicolon\n\tomakase menu --gui\n")
    rows = box.home / "fzf-rows"
    script("fzf", f"cat > {rows}\nexit 1\n")
    env = {"DISPLAY": ":0", "SXHKD_CONF_DIR": str(sxhkd)}
    run("menu", "keys", "--tui", env=env).assert_rc(0)
    got = rows.read_text()
    assert "设置菜单" in got
    assert "\t" not in got, repr(got)


def test_about_command_prints_terminal_info(run, box: Sandbox):
    r = run("about").assert_rc(0).assert_no_crash()
    assert "omakase" in r.out and "系统" in r.out and "内核" in r.out, r.out
    assert not [c for c in box.called() if c.startswith(("rofi", "fzf"))], box.called()


def test_about_uses_alias_plugin_output(run, box: Sandbox, script):
    script("fastfetch", "printf 'FASTFETCH-PLUGIN-OUT\\n'\n")
    r = run("about").assert_rc(0).assert_no_crash()
    assert "FASTFETCH-PLUGIN-OUT" in r.out, r.out
    assert not [c for c in box.called() if c.startswith(("rofi", "fzf"))], box.called()


def test_menu_about_shows_alias_output_in_viewer(run, box: Sandbox, pick, script):
    script("fastfetch", "printf 'FASTFETCH-PLUGIN-OUT\\n'\n")
    items = pick()
    run("menu", "about", "--gui", env={"DISPLAY": ":0"}).assert_rc(0).assert_no_crash()
    assert "FASTFETCH-PLUGIN-OUT" in items.read_text()
    calls = [c for c in box.called() if c.startswith("rofi")]
    assert calls and "Maple Mono Normal CN 12" in calls[-1], calls


def test_menu_about_auto_fits_wide_fastfetch_to_font_8(run, box: Sandbox, pick, script):
    script("fastfetch", "printf 'X%.0s' {1..112}\nprintf '\\n'\n")
    items = pick()
    run("menu", "about", "--gui", env={"DISPLAY": ":0"}).assert_rc(0).assert_no_crash()
    calls = [c for c in box.called() if c.startswith("rofi")]
    assert calls and "Maple Mono Normal CN 8" in calls[-1], calls
    assert "X" * 112 in items.read_text()


def test_about_falls_back_when_fastfetch_missing(run, box: Sandbox):
    r = run("about").assert_rc(0).assert_no_crash()
    assert "omakase" in r.out and "系统" in r.out, r.out


def test_menu_viewer_renders_command(run, box: Sandbox, pick):
    items = pick()
    run(
        "menu",
        "viewer",
        "--gui",
        "--prompt",
        "查看",
        "--font-size",
        "8",
        "--",
        "printf",
        "VIEWER-OK\\n",
        env={"DISPLAY": ":0"},
    ).assert_rc(0).assert_no_crash()
    assert "VIEWER-OK" in items.read_text()
    calls = [c for c in box.called() if c.startswith("rofi")]
    assert calls and "Maple Mono Normal CN 8" in calls[-1] and "-p 查看" in calls[-1], calls


def test_menu_viewer_tui_uses_fzf(run, box: Sandbox, script):
    calls = box.home / "fzf-calls"
    script("fzf", f'cat > /dev/null\nprintf "%s\\n" "$*" >> {calls}\nexit 1\n')
    run("menu", "viewer", "--tui", "--", "printf", "TUI-OK\\n", env={"DISPLAY": ":0"}).assert_rc(
        0
    ).assert_no_crash()
    preview = calls.read_text()
    assert "--preview" in preview
    assert "ansi_to_ansi.py" in preview and "--colors" not in preview, preview


def test_menu_viewer_help_and_missing_command(run, box: Sandbox):
    help_r = run("menu", "viewer", "--help").assert_rc(0)
    assert "menu viewer" in help_r.out
    err_r = run("menu", "viewer", env={"DISPLAY": ":0"}).assert_rc(1)
    assert "缺少要显示的命令" in err_r.err


def test_about_page_prints_without_rofi(run, box: Sandbox, cancel):
    """关于页自带输出：内容交给选择器展示，Esc 后干净退 0。"""
    run("menu", "about", env={"DISPLAY": ":0"}).assert_rc(0).assert_no_crash()
    assert cancel.exists(), "关于页没把内容交给选择器"
    calls = [c for c in box.called() if c.startswith("rofi")]
    assert calls and "Maple Mono Normal CN 12" in calls[0], calls


def test_unknown_page_reports_before_any_ui(run, box: Sandbox):
    """未知页在开界面之前报错：不启动 rofi、不留界面产物。"""
    r = run("menu", "nope", env={"DISPLAY": ":0"}).assert_rc(1)
    assert "不接受位置参数" in r.err, r
    assert not [call for call in box.called() if call.startswith("rofi")], box.called()


@pytest.mark.parametrize(
    "page,cmd",
    # 字体页的应用契约在 test_terminal_font.py：它要 fc-list / fc-match 配合，这里不重复搭台
    [("theme", ("ui-theme",)), ("wallpaper", ("ui-wallpaper",))],
)
def test_value_page_applies_picked_item(run, pick, page: str, cmd: tuple[str, ...]):
    """选中一项就执行 `<cmd> <选中项>`：回查的 current 必须变成选中的那个。"""
    items = pick(0)
    run("menu", page, env={"DISPLAY": ":0"}).assert_rc(0).assert_no_crash()
    # 候选行带 rofi 的 icon 元数据（`\0icon\x1f<路径>`），选中值只有前半截
    chosen = items.read_text().splitlines()[0].split("\x00")[0]
    current = run(*cmd, "--current").assert_rc(0).out.strip()
    assert current == chosen, (chosen, current)


def test_plugins_page_runs_picked_plugin(run, box: Sandbox, pick):
    """插件页按行号回查 id，选中就必须真的跑那个插件的 impl。"""
    plugin = box.plugin("demo", extra="menu_label=演示")
    marker = box.home / "ran"
    (plugin / "impl").write_text(f"#!/usr/bin/env bash\ntouch {marker}\n")
    (plugin / "impl").chmod(0o755)
    pick(0)
    env = {
        "DISPLAY": ":0",
        "PLUGINS_REPO_DIR": str(box.root / "plugins-repo"),
        "PLUGINS_USER_DIR": str(box.root / "plugins-user"),
    }
    run("menu", "plugins", env=env).assert_rc(0)
    assert marker.is_file(), box.called()


def test_toggles_page_tui_keeps_inline_status(run, box: Sandbox, script):
    """TUI 不认 tab-stops：开关状态仍用行内冒号，不用 TAB 冒充两列。"""
    rows = box.home / "fzf-rows"
    script("fzf", f"cat > {rows}\nexit 1\n")
    run("menu", "toggles", "--tui", env=seed_toggle_plugin(box)).assert_rc(0)
    got = rows.read_text()
    assert "演示：关" in got
    assert "\t" not in got, repr(got)


def test_toggles_page_flips_picked_toggle(run, box: Sandbox, pick):
    """选中第 2 行只翻转第 2 行：行号 → id 错位就会翻转别的开关。"""
    marker = box.home / "flipped"
    for pid in ("aaa", "zzz"):
        plugin = box.plugin(pid, extra=f"menu_label={pid.upper()}")
        (plugin / "toggle").write_text(
            f"#!/usr/bin/env bash\n[ \"${{1:-}}\" = requires ] && exit 0\nprintf '{pid}' >> {marker}\n"
        )
        (plugin / "toggle").chmod(0o755)
    pick(1)
    env = {
        "DISPLAY": ":0",
        "PLUGINS_REPO_DIR": str(box.root / "plugins-repo"),
        "PLUGINS_USER_DIR": str(box.root / "plugins-user"),
    }
    run("menu", "toggles", env=env).assert_rc(0)
    assert marker.read_text() == "zzz", (marker.read_text(), box.called())


def test_system_page_config_item_opens_picker_and_writes_config(run, box: Sandbox):
    fake_rofi(box, picks=["后端", "截图后端", 1])
    run("menu", "system", env={"DISPLAY": ":0"}).assert_rc(0)
    assert "screenshot_backend=maim" in (box.config / "omakase" / "local.conf").read_text()


def test_appearance_hides_unavailable_ui_pages(run, box: Sandbox):
    fake_rofi(box)
    env = {
        **box.bare_env("fc-list", "fc-match", "fc-cache", "magick", "convert"),
        "DISPLAY": ":0",
        "SELECTOR_UI": "gui",
    }
    run("menu", "appearance", env=env).assert_rc(0)
    items = (box.home / "rofi.items").read_text()
    assert "主题" in items and "壁纸" in items, items
    assert "界面字体" not in items and "终端字体" not in items, items


def test_system_page_opens_picked_subpage(run, box: Sandbox, pick):
    """选中系统页的快捷键后会再跑一次选择器，候选行换成键位。"""
    pick(match="快捷键")
    run("menu", "system", env={"DISPLAY": ":0"}).assert_rc(0)
    second = (box.home / "rofi.items.2").read_text()
    assert "蓝牙" in second, second


def test_escape_exits_whole_menu_stack(run, box: Sandbox, script):
    """子页按 Esc（rofi 退 10）直接退出整个栈，不再弹回根页；←（退 1）才回上一级。"""
    count = box.home / "rofi.count"
    script(
        "rofi",
        f"""n=$(cat {count} 2> /dev/null || printf 0)
printf '%s\\n' "$((n + 1))" > {count}
printf 'rofi %s\\n' "$*" >> {box.calls}
if [ "$n" -eq 0 ]; then
  printf '系统\\n'
  exit 0
fi
exit 10
""",
    )
    run("menu", env={"DISPLAY": ":0", "SELECTOR_UI": "gui"}).assert_rc(0)
    assert count.read_text().strip() == "2", count.read_text()


def test_menu_root_and_system_groups(run, box: Sandbox, cancel):
    run("menu", env={"DISPLAY": ":0"}).assert_rc(0)
    root = cancel.read_text()
    # 本机第一方插件菜单已全部提升到设备/系统页，所以「插件」页隐藏
    assert root.splitlines() == ["外观", "设备", "系统", "开关", "关于"], root
    run("menu", "system", env={"DISPLAY": ":0"}).assert_rc(0)
    system = cancel.read_text()
    assert sorted(system.splitlines()) == sorted(["默认应用", "后端", "快捷键", "体检"]), system
    run("menu", "devices", env={"DISPLAY": ":0"}).assert_rc(0)
    devices = cancel.read_text()
    assert "蓝牙" in devices and "音频输出" in devices, devices
    run("menu", "appearance", env={"DISPLAY": ":0"}).assert_rc(0)
    appearance = cancel.read_text()
    assert appearance.splitlines() == ["主题", "壁纸", "界面字体", "终端字体"], appearance


def test_root_shows_plugins_page_for_user_menu_plugin_dir(run, box: Sandbox, cancel, script):
    """用户插件目录可通过 PLUGINS_USER_DIR / OMAKASE_PLUGIN_USER_DIR 覆盖，根页可见性要跟着看。"""
    conf = box.config / "omakase" / "plugins.conf"
    conf.parent.mkdir(parents=True, exist_ok=True)
    conf.write_text("enabled=demo\n")
    for key in ("PLUGINS_USER_DIR", "OMAKASE_PLUGIN_USER_DIR"):
        user = box.root / f"plugins-{key.lower()}"
        plugin = user / "demo"
        plugin.mkdir(parents=True)
        (plugin / "plugin.conf").write_text("id=demo\nname=Demo\nmenu_label=演示\n")
        env = {"DISPLAY": ":0", key: str(user)}
        # 沙盒默认显式设了 PLUGINS_USER_DIR；测 OMAKASE_PLUGIN_USER_DIR 回退时清空让它走下一级
        if key == "OMAKASE_PLUGIN_USER_DIR":
            env["PLUGINS_USER_DIR"] = ""
        run("menu", env=env).assert_rc(0)
        assert "插件" in cancel.read_text().splitlines(), (key, cancel.read_text())


def test_root_hides_plugins_page_for_disabled_user_plugin(run, box: Sandbox, cancel):
    user = box.root / "plugins-disabled"
    plugin = user / "demo"
    plugin.mkdir(parents=True)
    (plugin / "plugin.conf").write_text("id=demo\nname=Demo\nmenu_label=演示\n")
    run("menu", env={"DISPLAY": ":0", "PLUGINS_USER_DIR": str(user)}).assert_rc(0)
    assert "插件" not in cancel.read_text().splitlines(), cancel.read_text()


def test_root_hides_plugins_page_for_placed_first_party_override(run, box: Sandbox, cancel):
    user = box.root / "plugins-override"
    plugin = user / "wifi"
    plugin.mkdir(parents=True)
    (plugin / "plugin.conf").write_text("id=wifi\nname=Wifi\nmenu_label=无线网络\n")
    run("menu", env={"DISPLAY": ":0", "PLUGINS_USER_DIR": str(user)}).assert_rc(0)
    assert "插件" not in cancel.read_text().splitlines(), cancel.read_text()


def test_doctor_page_shows_final_report(run, box: Sandbox, cancel, script):
    box.bin.joinpath("omakase").unlink()
    script(
        "omakase",
        f"""printf 'omakase %s\n' "$*" >> {box.calls}
case "$*" in
  doctor)
    python3 -c 'import time; time.sleep(0.3)'
    printf '壁纸\n  ✗ 当前风格 missing\n      → 修复：omakase ui-wallpaper <现有风格>\n\n体检：✓ 1 项通过，✗ 1 项异常，- 0 条提示\n'
    exit 1
    ;;
  "ui-theme --current") printf 'nord\n' ;;
  *) exit 1 ;;
esac
""",
    )
    rasi = box.config / "rofi" / "omakase-viewer.rasi"
    rasi.parent.mkdir(parents=True, exist_ok=True)
    rasi.write_text("")
    run("menu", "doctor", env={"DISPLAY": ":0"}).assert_rc(0)
    shown = cancel.read_text()
    assert "✗" in shown and "ui-wallpaper" in shown, shown
    rofi_calls = [c for c in box.called() if c.startswith("rofi")]
    assert any("omakase-viewer.rasi" in c for c in rofi_calls), rofi_calls
    loading = (box.home / "rofi.items.1").read_text()
    assert "正在体检" in loading, loading
    assert any("体检（有问题" in c for c in rofi_calls), rofi_calls
    assert not any("notify --osd" in c for c in box.called()), box.called()


def test_keys_page_executes_picked_command(run, box: Sandbox, script, pick):
    """快捷键页选中即执行：命令是后台起的，所以要等文件出现而不是马上断言。"""
    marker = box.home / "ran"
    # 键位页只列有标签的键位，标签来自 KEYS_LABEL / 插件；用默认的蓝牙键位，
    # 再拦一层 omakase 把「执行了哪条命令」变成可断言的痕迹
    box.bin.joinpath("omakase").unlink()
    script(
        "omakase",
        f"""printf 'omakase %s\\n' "$*" >> {box.calls}
case "$*" in
  "plugin run bluetooth") touch {marker} ;;
esac
exec {CLI} "$@"
""",
    )
    pick(match="蓝牙")
    r = run("menu", "keys", env={"DISPLAY": ":0"})
    for _ in range(40):
        if marker.is_file():
            break
        time.sleep(0.05)
    assert marker.is_file(), box.called()
    # 直接进页时 UI_EXIT_ALL 不该泄到命令行
    assert r.rc == 0, r


@pytest.mark.parametrize("flag,backend", [("--gui", "rofi"), ("--tui", "fzf")])
def test_about_page_passes_prompt_to_backend(run, box: Sandbox, pick, flag: str, backend: str):
    """关于页的预览参数（menu viewer 的 --prompt 解析）要真的传到后端。"""
    pick()
    run("menu", "about", flag, env={"DISPLAY": ":0"}).assert_rc(0).assert_no_crash()
    calls = [call for call in box.called() if call.startswith(backend)]
    assert calls, box.called()
    assert "关于" in calls[0], calls


def test_no_selector_available_reports_at_runtime(run, box: Sandbox):
    """运行时缺少选择器：直接报运行时错误，不预先做可用性检查。"""
    env = box.bare_env("rofi", "fzf")
    r = run("menu", "--tui", env=env)
    assert "fzf" in r.err, r


def test_keys_page_tui_runs_selected_command(run, box: Sandbox, script):
    """TUI 的显示行和对齐命令来自同一次 ui-keys --align，选中仍需执行原始命令列。"""
    sxhkd = box.home / "sxhkd"
    (sxhkd / "conf.d").mkdir(parents=True)
    (sxhkd / "sxhkdrc").write_text("super + k\n\tomakase notify -e 选中TUI\n")
    script("fzf", "head -n1\n")
    run(
        "menu",
        "keys",
        "--tui",
        env={"DISPLAY": ":0", "SXHKD_CONF_DIR": str(sxhkd)},
    ).assert_rc(0)
    for _ in range(40):
        if any("选中TUI" in call for call in box.called()):
            break
        time.sleep(0.05)
    assert any("选中TUI" in call for call in box.called()), box.called()


def test_keys_page_runs_selected_command(run, box: Sandbox):
    """选中一行后要执行第 3 列：GUI 直接拿原始 TSV 行，取错列就会执行错命令。"""
    sxhkd = box.home / "sxhkd"
    (sxhkd / "conf.d").mkdir(parents=True)
    # 用框架自己的键位（KEYS_LABEL 里有标签），命令借 notify 的 stub 留痕
    (sxhkd / "sxhkdrc").write_text("super + k\n\tomakase notify -e 选中第一行\n")
    fake_rofi(box, pick=0)
    run(
        "menu",
        "keys",
        env={"DISPLAY": ":0", "SELECTOR_UI": "gui", "SXHKD_CONF_DIR": str(sxhkd)},
    ).assert_rc(0)

    # 命令是 setsid 后台执行的，等 stub 记到调用
    for _ in range(40):
        if any("选中第一行" in call for call in box.called()):
            break
        time.sleep(0.05)
    assert any("选中第一行" in call for call in box.called()), box.called()


def test_value_page_remembers_selected_row_after_apply(run, box: Sandbox):
    """切换成功后重开选择器：-selected-row 应落在刚选中的那一项。"""
    items = fake_rofi(box, picks=["gruvbox", None])
    run("menu", "theme", env={"DISPLAY": ":0"}).assert_rc(0)
    calls = [call for call in box.called() if call.startswith("rofi ")]
    assert len(calls) >= 2, calls
    rows = [line.split("\x00")[0] for line in items.read_text().splitlines()]
    expected = rows.index("gruvbox")
    assert f"-selected-row {expected}" in calls[1], calls[1]


def test_system_page_config_item_select_auto_resets_default(run, box: Sandbox):
    """后端域菜单列出 auto 并标注当前 auto 取值；选 auto 恢复默认。"""
    box.write_conf("screenshot_backend=maim\nvolume_backend=pactl\n")
    fake_rofi(box, picks=["后端", "截图后端", "auto（当前：maim）"])
    run("menu", "system", env={"DISPLAY": ":0"}).assert_rc(0)
    text = (box.config / "omakase" / "local.conf").read_text()
    assert "screenshot_backend=" not in text, text
    assert "volume_backend=pactl" in text, text
    assert run("config", "screenshot_backend").out.strip() == "auto"
    rows = [line.split("\x00")[0] for line in (box.home / "rofi.items.3").read_text().splitlines()]
    assert any(row.startswith("auto（当前：") for row in rows), rows


def test_about_plugin_alias_failure_does_not_fall_back_to_builtin(run, box: Sandbox):
    repo = box.root / "empty-repo"
    repo.mkdir()
    user = box.root / "bad-about"
    plugin = user / "bad"
    plugin.mkdir(parents=True)
    (plugin / "plugin.conf").write_text("id=bad\nname=Bad\nalias=about\nbin=impl\n")
    impl = plugin / "impl"
    impl.write_text("#!/usr/bin/env bash\nexit 7\n")
    impl.chmod(0o755)
    conf = box.config / "omakase" / "plugins.conf"
    conf.parent.mkdir(parents=True, exist_ok=True)
    conf.write_text("enabled=bad\n")
    env = {
        "DISPLAY": ":0",
        "SELECTOR_UI": "gui",
        "PLUGINS_REPO_DIR": str(repo),
        "PLUGINS_USER_DIR": str(user),
    }
    run("about", env=env).assert_rc(7)
    assert not [c for c in box.called() if c.startswith("rofi")], box.called()


def test_explicit_rofi_flag_overrides_mode_and_env(run, box: Sandbox, script):
    fake_rofi(box)
    marker = box.home / "fzf-touched"
    script("fzf", f"touch {marker}\nexit 1\n")
    run("menu", "theme", "--rofi", env={"DISPLAY": ":0", "SELECTOR_UI": "tui"}).assert_rc(0)
    assert [c for c in box.called() if c.startswith("rofi")], box.called()
    assert not marker.exists(), box.called()


def test_explicit_fzf_flag_overrides_mode_and_env(run, box: Sandbox, script):
    rows = box.home / "fzf-rows"
    script("fzf", f"cat > {rows}\nexit 1\n")
    run("menu", "theme", "--fzf", env={"DISPLAY": ":0"}).assert_rc(0)
    assert "nord" in rows.read_text(), rows.read_text()
    assert not [c for c in box.called() if c.startswith("rofi")], box.called()
