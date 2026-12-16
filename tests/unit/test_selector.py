"""menu/selector.sh 的图标行拼装：映射批量与逐行命令两条路径。"""

from __future__ import annotations

import shutil
import subprocess

import pytest

from support.omakase import Sandbox

PRELUDE = 'source "$OMAKASE_HOME/menu/selector.sh"\n'


def test_rows_from_map_adds_icon_only_when_file_exists(sh, box: Sandbox):
    icons = box.home / "icons"
    icons.mkdir()
    (icons / "a.png").write_bytes(b"png")
    mapping = box.home / "map.tsv"
    mapping.write_text(f"a\t{icons / 'a.png'}\nb\t{icons / 'missing.png'}\n")
    r = sh(
        f"{PRELUDE}_rofi_rows_from_map \"{mapping}\" <<< $'a\\nb\\n\\nc'",
    ).assert_rc(0)
    out = r.out
    assert f"a\x00icon\x1f{icons / 'a.png'}" in out, repr(out)
    assert "b\n" in out and "icon" not in out.split("b\n", 1)[1], repr(out)
    assert "c\n" in out and out.count("\x00icon") == 1, repr(out)


def test_rows_from_cmd_runs_workers_and_keeps_row_order(sh, box: Sandbox, script):
    icons = box.home / "icons"
    icons.mkdir()
    (icons / "a.png").write_bytes(b"a")
    (icons / "c.png").write_bytes(b"c")
    script("icon_for", f'printf "%s/%s.png" {icons} "$1"\n')
    image_cmd = f"{box.bin}/icon_for {{}}"
    r = sh(
        f"{PRELUDE}_rofi_rows_from_cmd {image_cmd!r} <<< $'c\\nb\\na'",
        env={"ROFI_IMAGE_JOBS": "2"},
    ).assert_rc(0)
    lines = r.out.splitlines()
    assert len(lines) == 3, repr(r.out)
    assert lines[0].startswith("c\x00icon\x1f"), repr(lines[0])
    assert lines[1] == "b", repr(lines[1])
    assert lines[2].startswith("a\x00icon\x1f"), repr(lines[2])


def test_parse_args_defaults_and_all_options(sh):
    r = sh(
        f"""{PRELUDE}_selector_parse_args -p 提示 -h 头 -d 数据 -s 选中 -H 50% -i 命令 -I 映射 -W left:40% --unknown x
printf '%s|%s|%s|%s|%s|%s|%s|%s' "$SELECTOR_PROMPT" "$SELECTOR_HEADER" "$SELECTOR_DATA" "$SELECTOR_SELECTED" "$SELECTOR_HEIGHT" "$SELECTOR_IMAGE_CMD" "$SELECTOR_ICON_MAP" "$SELECTOR_PREVIEW_WINDOW"
"""
    ).assert_rc(0)
    assert r.out == "提示|头|数据|选中|50%|命令|映射|left:40%", r.out


def test_kitty_graphics_supported_env_checks(sh, box: Sandbox, script):
    cases = [
        ({"GHOSTTY_RESOURCES_DIR": "/x"}, 0),
        ({"KITTY_WINDOW_ID": "1"}, 0),
        ({"TERM": "xterm-kitty"}, 0),
        ({"TERM": "xterm-ghostty"}, 0),
        ({"TERM_PROGRAM": "WezTerm"}, 0),
        ({"TERM": "xterm-256color"}, 1),
    ]
    for env, expected in cases:
        r = sh(f"{PRELUDE}kitty_graphics_supported", env=env)
        assert r.rc == expected, (env, r)
    script("tmux", "printf 'xterm-ghostty\n'\n")
    r = sh(f"{PRELUDE}kitty_graphics_supported", env={"TMUX": "x", "TERM": "screen"})
    assert r.rc == 0, r


def test_fzf_selector_preview_branch_and_selected_row(sh, box: Sandbox, script):
    script("fzf", f"printf 'fzf %s\n' \"$*\" >> {box.calls}\nhead -n1\n")
    r = sh(
        f"""{PRELUDE}SELECTOR_UI=tui
printf '%s' "$(fzf_selector -p 提示 -h 头 -d $'a\nb\nc' -s b -i 'printf %s' 2>/dev/null)"
""",
        env={"KITTY_WINDOW_ID": "1"},
    ).assert_rc(0)
    assert r.out == "a", r.out
    call = next(c for c in box.called() if c.startswith("fzf"))
    assert "--preview" in call and "image_preview.py" in call, call
    assert "--bind load:pos:2" in call, call
    assert "--no-preview" not in call, call

    box.calls.unlink(missing_ok=True)
    r = sh(
        f"""{PRELUDE}SELECTOR_UI=tui
printf '%s' "$(fzf_selector -p 提示 -d $'a\nb' -i 'printf %s' 2>/dev/null)"
""",
        env={"TERM": "xterm-256color"},
    ).assert_rc(0)
    call = next(c for c in box.called() if c.startswith("fzf"))
    assert "--no-preview" in call and "--preview " not in call, call


def test_selector_available_ui_and_none(sh, box: Sandbox):
    r = sh(f"{PRELUDE}selector_available_ui", env={"DISPLAY": ":0"}).assert_rc(0)
    assert r.out == "gui", r.out
    r = sh(
        f"{PRELUDE}selector_available_ui",
        env={"DISPLAY": "", **box.bare_env("rofi")},
    ).assert_rc(0)
    assert r.out == "tui", r.out
    r = sh(
        f"{PRELUDE}selector_available_ui",
        env={"DISPLAY": "", **box.bare_env("rofi", "fzf")},
    ).assert_rc(1)
    assert r.out == "", r.out


def test_rofi_busy_guard_ignores_missing_stale_and_other_processes(sh, box: Sandbox):
    pidfile = box.run / "rofi.pid"
    r = sh(f"{PRELUDE}rofi_busy_guard", env={"XDG_RUNTIME_DIR": str(box.run)})
    assert r.rc == 1
    pidfile.write_text("not-a-pid\n")
    r = sh(f"{PRELUDE}rofi_busy_guard", env={"XDG_RUNTIME_DIR": str(box.run)})
    assert r.rc == 1
    pidfile.write_text("99999999\n")
    r = sh(f"{PRELUDE}rofi_busy_guard", env={"XDG_RUNTIME_DIR": str(box.run)})
    assert r.rc == 1
    r = sh(
        f'{PRELUDE}printf \'%s\\n\' "$$" > "{pidfile}"\nrofi_busy_guard',
        env={"XDG_RUNTIME_DIR": str(box.run)},
    )
    assert r.rc == 1, "存活但不是 rofi 的进程应放行"


def test_rofi_busy_guard_reports_running_rofi(sh, box: Sandbox, tmp_path):
    sleep_bin = shutil.which("sleep", path="/usr/bin:/bin") or shutil.which("sleep")
    if not sleep_bin:
        pytest.skip("系统没有 sleep，无法构造 rofi 进程")
    fake = tmp_path / "rofi"
    shutil.copy2(sleep_bin, fake)
    proc = subprocess.Popen([str(fake), "30"])
    try:
        pidfile = box.run / "rofi.pid"
        pidfile.write_text(f"{proc.pid}\n")
        r = sh(
            f"{PRELUDE}rofi_busy_guard",
            env={"XDG_RUNTIME_DIR": str(box.run), "DISPLAY": ""},
        )
        assert r.rc == 0, r
        assert "另一个 rofi 还开着" in r.err, r
    finally:
        proc.terminate()
        proc.wait(timeout=5)


def test_rows_from_cmd_reports_missing_workers(sh):
    r = sh(
        f"{PRELUDE}_rofi_rows_from_cmd 'printf %s' <<< a",
        env={"ROFI_IMAGE_JOBS": "bogus"},
    ).assert_rc(1)
    assert "图标解析失败" in r.err, r


def test_rofi_selector_chooses_menu_or_preview_theme(sh, box: Sandbox, script):
    theme_dir = box.config / "rofi"
    theme_dir.mkdir()
    menu_theme = theme_dir / "omakase-menu.rasi"
    preview_theme = theme_dir / "omakase-preview.rasi"
    menu_theme.write_text("")
    preview_theme.write_text("")
    stdin_file = box.home / "rofi-in"
    script(
        "rofi",
        f"""printf 'rofi %s\n' "$*" >> {box.calls}
cat > {stdin_file}
printf 'a\n'
""",
    )
    r = sh(
        f"{PRELUDE}rofi_selector -p 提示 -d \"$(printf 'a\\nb')\"",
        env={"DISPLAY": ":0", "XDG_RUNTIME_DIR": str(box.run)},
    ).assert_rc(0)
    assert r.out == "a\n", r.out
    calls = [c for c in box.called() if c.startswith("rofi")]
    assert f"-theme {menu_theme}" in calls[0], calls[0]
    assert stdin_file.read_text() == "a\nb\n"

    box.calls.unlink(missing_ok=True)
    icons = box.home / "icons"
    icons.mkdir()
    (icons / "a.png").write_bytes(b"x")
    mapping = box.home / "map.tsv"
    mapping.write_text(f"a\t{icons / 'a.png'}\n")
    sh(
        f'{PRELUDE}rofi_selector -p 提示 -d "$(printf \'a\\nb\')" -s b -I "{mapping}"',
        env={"DISPLAY": ":0", "XDG_RUNTIME_DIR": str(box.run)},
    ).assert_rc(0)
    calls = [c for c in box.called() if c.startswith("rofi")]
    assert f"-theme {preview_theme}" in calls[0], calls[0]
    assert "-selected-row 1" in calls[0], calls[0]
    assert "\x00icon\x1f" in stdin_file.read_text(), repr(stdin_file.read_text())
