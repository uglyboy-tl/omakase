"""menu/ui.sh：模式固定映射到后端（gui -> rofi，tui -> fzf）。"""

from __future__ import annotations

PRELUDE = 'source "$OMAKASE_HOME/menu/ui.sh"\n'


def test_mode_mapping_is_fixed(sh):
    for mode, backend in (("gui", "rofi"), ("tui", "fzf"), ("rofi", "rofi"), ("fzf", "fzf")):
        r = sh(f"{PRELUDE}_ui_resolve_backend {mode}").assert_rc(0)
        assert r.out == backend, r.out


def test_unknown_mode_or_backend_errors(sh):
    r = sh(f"{PRELUDE}_ui_resolve_backend bogus").assert_rc(1)
    assert "未知界面模式或后端" in r.err, r
    r = sh(f"{PRELUDE}UI_BACKEND=nope\n_ui_load_backend").assert_rc(1)
    assert "未知界面后端" in r.err, r


def test_ui_show_maps_back_and_exit_all_and_reports_errors(sh, script, box):
    """查看窗：0/1 -> 0；10 透传退出整栈；其他码报错并返回。"""
    path = box.home / "preview.txt"
    path.write_text("x\n")
    code = f'{PRELUDE}SELECTOR_UI=gui\nui_show --file "{path}" --prompt 预览 --font-size 12'
    script("rofi", "cat >/dev/null\nexit 1\n")
    assert sh(code).rc == 0
    script("rofi", "cat >/dev/null\nexit 10\n")
    assert sh(code).rc == 10
    script("rofi", "cat >/dev/null\nexit 2\n")
    r = sh(code).assert_rc(2)
    assert "查看窗启动失败" in r.err, r


def test_ui_show_skips_empty_file(sh, box):
    path = box.home / "empty.txt"
    path.write_text("")
    r = sh(f'{PRELUDE}SELECTOR_UI=gui\nui_show --file "{path}"')
    assert r.rc == 0
    assert not [c for c in box.called() if c.startswith("rofi")], box.called()


def test_ui_show_missing_backend_reports_error(sh, box):
    path = box.home / "viewer.txt"
    path.write_text("x\n")
    r = sh(
        f'{PRELUDE}SELECTOR_UI=tui\nui_show --file "{path}"',
        env={"DISPLAY": "", **box.bare_env("fzf")},
    )
    assert r.rc != 0, r
    assert "查看窗启动失败" in r.err, r


def test_ui_show_captures_command_output(sh, script, box):
    seen = box.home / "viewer-in"
    script("rofi", f'printf "rofi %s\\n" "$*" >> {box.calls}\ncat > {seen}\nexit 1\n')
    sh(
        f'{PRELUDE}SELECTOR_UI=gui\nui_show --prompt 测试 --font-size 8 -- printf "VIEWER-OK\\n"',
        env={"DISPLAY": ":0"},
    ).assert_rc(0)
    assert "VIEWER-OK" in seen.read_text(), seen.read_text()
    calls = [c for c in box.called() if c.startswith("rofi")]
    assert calls and "-p 测试" in calls[-1], calls


def test_ui_show_injects_colors_only_for_backends_that_support_it(sh, box):
    path = box.home / "preview.txt"
    path.write_text("x\n")
    code = f'''{PRELUDE}UI_BACKEND=rofi
_ui_load_backend
_ui_colors_file() {{ printf '/tmp/colors.toml'; }}
rofi_show() {{ printf '%s|' "$@"; }}
ui_show --file "{path}" --prompt P --font-size 9
'''
    r = sh(code).assert_rc(0)
    assert r.out == f"{path}|P|9|/tmp/colors.toml|", r.out

    code = f'''{PRELUDE}UI_BACKEND=fzf
_ui_load_backend
_ui_colors_file() {{ printf 'CALLED' >&2; }}
fzf_show() {{ printf '%s|' "$@"; }}
ui_show --file "{path}" --prompt P --font-size 9
'''
    r = sh(code).assert_rc(0)
    assert r.out == f"{path}|P|9||", r.out
    assert "CALLED" not in r.err, r.err
