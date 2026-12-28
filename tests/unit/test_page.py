"""菜单底座：选择器调用形状、循环退出语义。

`page_loop` / `ui_select` 从 CLI 触达要真 rofi 或 pty，所以直接调函数；
每个用例只跑一圈就取消，不会挂住。

"""

from __future__ import annotations

from support.fakes import fake_rofi

PRELUDE = 'source "$OMAKASE_HOME/menu/page.sh"\n'


def rofi_echo(box, *answers: str) -> None:
    """假 rofi：按顺序返回预设行；空行 = 取消（退 1）。"""
    fake_rofi(box, answers=list(answers), empty_cancels=True)


def test_ui_select_returns_chosen_line(sh, script, box):
    rofi_echo(box, "第二个")
    out = sh(
        f'{PRELUDE}SELECTOR_UI=gui\nprintf "%s" "$(ui_select -p 提示 -d "第一个\\n第二个")"',
        env={"DISPLAY": ":0"},
    ).assert_rc(0)
    assert out.out == "第二个", out


def test_ui_select_passes_prompt_and_data_to_rofi(sh, script, box):
    rofi_echo(box, "")
    sh(
        f'{PRELUDE}SELECTOR_UI=gui\nui_select -p 选一项 -d "甲\\n乙"',
        env={"DISPLAY": ":0"},
    ).assert_rc(1)
    call = next(c for c in box.called() if c.startswith("rofi"))
    assert "-p" in call and "选一项" in call, call


def test_ui_select_treats_cancel_as_failure(sh, script, box):
    rofi_echo(box)
    sh(f"{PRELUDE}SELECTOR_UI=gui\nui_select -p 提示 -d 甲", env={"DISPLAY": ":0"}).assert_rc(1)


def test_ui_select_tui_uses_fzf(sh, script, box):
    queue = box.home / "fzf-q"
    queue.write_text("甲\n")
    seen = box.home / "fzf-n"
    script(
        "fzf",
        f"""n=$(cat {seen} 2> /dev/null || echo 0)
printf '%s\\n' "$n" > {seen}
printf 'fzf %s\\n' "$*" >> {box.calls}
[ "$n" = 0 ] || exit 1
printf '\\n'
cat {queue}
""",
    )
    out = sh(
        f'{PRELUDE}SELECTOR_UI=tui\nprintf "%s" "$(ui_select -p 提示 -d "甲\\n乙")"',
        env={"DISPLAY": ""},
    ).assert_rc(0)
    assert out.out == "甲", out
    assert any(c.startswith("fzf") for c in box.called()), box.called()
    assert not [c for c in box.called() if c.startswith("rofi")], "tui 模式不该碰 rofi"


def test_ui_select_missing_backend_reports_error(sh, box):
    r = sh(
        f"{PRELUDE}SELECTOR_UI=gui\nui_select -p 提示 -d 甲",
        env={"DISPLAY": "", **box.bare_env("rofi", "fzf")},
    )
    assert r.rc != 0, r
    assert "rofi" in r.err, r


def test_page_pick_tui_wires_image_preview(sh, script, box):
    """fzf 支持 preview 能力：page_pick 必须传逐行 -i，不能只取图标映射。"""
    nfile = box.home / "fzf-n"
    script(
        "fzf",
        f"""n=$(cat {nfile} 2> /dev/null || echo 0)
printf '%s\n' "$((n + 1))" > {nfile}
printf 'fzf %s\n' "$*" >> {box.calls}
[ "$n" = 0 ] || exit 1
printf '\n'
head -n1
""",
    )
    sh(
        PRELUDE
        + "SELECTOR_UI=tui\n"
        + "pick() { case \"${1:-}\" in --current) printf 甲 ;; --list) printf '甲\\n乙\\n' ;; --preview) printf /tmp/x.png ;; esac }\n"
        + "page_pick 项 pick\n",
        env={"DISPLAY": ""},
    ).assert_rc(0)
    call = next(c for c in box.called() if c.startswith("fzf"))
    assert "fzf-preview.sh" in call and "pick --preview {}" in call, call


def test_page_loop_empty_page_is_not_an_error(sh, script, box):
    rofi_echo(box)
    r = sh(
        f"{PRELUDE}items() {{ :; }}\nhandler() {{ :; }}\nSELECTOR_UI=gui\npage_loop 设置 items handler",
        env={"DISPLAY": ":0"},
    ).assert_rc(2)
    assert "没有任何可选项" in r.err, r


def test_page_loop_propagates_handler_failure(sh, script, box):
    rofi_echo(box, "甲")
    r = sh(
        f'{PRELUDE}items() {{ printf "%s\\n" 甲; }}\nhandler() {{ return 3; }}\n'
        "SELECTOR_UI=gui\npage_loop 提示 items handler",
        env={"DISPLAY": ":0"},
    ).assert_rc(3)
    assert r.rc == 3, r


def test_page_loop_root_exits_zero_on_exit_all(sh, script, box):
    """子页返回 UI_EXIT_ALL 表示「退出整个菜单栈」，根菜单把它翻成 0。"""
    rofi_echo(box, "甲")
    r = sh(
        f'{PRELUDE}items() {{ printf "%s\\n" 甲; }}\nhandler() {{ return $UI_EXIT_ALL; }}\n'
        "SELECTOR_UI=gui\npage_loop 提示 items handler --root",
        env={"DISPLAY": ":0"},
    )
    assert r.rc == 0, r


def test_page_loop_non_root_reraises_exit_all(sh, script, box):
    rofi_echo(box, "甲")
    r = sh(
        f'{PRELUDE}items() {{ printf "%s\\n" 甲; }}\nhandler() {{ return $UI_EXIT_ALL; }}\n'
        "SELECTOR_UI=gui\npage_loop 提示 items handler",
        env={"DISPLAY": ":0"},
    ).assert_rc(10)
    assert r.rc == 10, r


def test_ui_select_preserves_rofi_exit_code(sh, script, box):
    """rofi 自定义键（Esc）返回 10：ui_select 不能把它压成 1，否则分不清退出与返回。"""
    script("rofi", "exit 10\n")
    r = sh(
        f"{PRELUDE}SELECTOR_UI=gui\nui_select -p 提示 -d 甲",
        env={"DISPLAY": ":0"},
    )
    assert r.rc == 10, r


def test_page_loop_esc_exits_all_from_root(sh, script, box):
    script("rofi", "exit 10\n")
    r = sh(
        f'{PRELUDE}items() {{ printf "%s\\n" 甲; }}\nhandler() {{ return 0; }}\n'
        "SELECTOR_UI=gui\npage_loop 提示 items handler --root",
        env={"DISPLAY": ":0"},
    )
    assert r.rc == 0, r


def test_page_loop_esc_exits_all_from_nested(sh, script, box):
    script("rofi", "exit 10\n")
    r = sh(
        f'{PRELUDE}items() {{ printf "%s\\n" 甲; }}\nhandler() {{ return 0; }}\n'
        "SELECTOR_UI=gui\npage_loop 提示 items handler",
        env={"DISPLAY": ":0"},
    )
    assert r.rc == 10, r


def test_page_loop_back_still_returns_up(sh, script, box):
    """← 仍走 kb-cancel（退 1）：只退出当前层，不会带着 UI_EXIT_ALL 上去。"""
    script("rofi", "exit 1\n")
    r = sh(
        f'{PRELUDE}items() {{ printf "%s\\n" 甲; }}\nhandler() {{ return 0; }}\n'
        "SELECTOR_UI=gui\npage_loop 提示 items handler",
        env={"DISPLAY": ":0"},
    )
    assert r.rc == 0, r


def test_page_loop_remembers_last_selected_row_across_rounds(sh, box):
    fake_rofi(box, picks=[1, 0, None])
    choices = box.home / "choices"
    sh(
        f'{PRELUDE}items() {{ printf "甲\\n乙\\n丙\\n"; }}\n'
        f'handler() {{ printf "%s\\n" "$1" >> {choices}; }}\n'
        "SELECTOR_UI=gui\npage_loop 提示 items handler",
        env={"DISPLAY": ":0"},
    ).assert_rc(0)
    assert choices.read_text().splitlines() == ["乙", "甲"], choices.read_text()
    calls = [c for c in box.called() if c.startswith("rofi")]
    assert "-selected-row 1" in calls[1], calls
    assert "-selected-row 0" in calls[2], calls


def test_ui_select_reset_binds_rofi_custom_key(sh, box):
    box.stub("rofi", exit_code=11)
    r = sh(
        f"{PRELUDE}SELECTOR_UI=gui\nui_select --reset -p 提示 -d 甲",
        env={"DISPLAY": ":0"},
    )
    assert r.rc == 11, r
    call = next(c for c in box.called() if c.startswith("rofi"))
    assert "-kb-custom-2 Alt+r" in call, call


def test_ui_select_reset_tui_uses_expect(sh, script, box):
    script(
        "fzf",
        f"printf 'fzf %s\\n' \"$*\" >> {box.calls}\ncat > /dev/null\nprintf 'alt-r\\n甲\\n'\nexit 0\n",
    )
    r = sh(
        f'{PRELUDE}SELECTOR_UI=tui\nui_select --reset -p 提示 -d "甲\\n乙"',
        env={"DISPLAY": ""},
    )
    assert r.rc == 11, r
    call = next(c for c in box.called() if c.startswith("fzf"))
    assert "--expect=esc,alt-r" in call, call


def test_page_log_redirect_honors_log_dir_and_trims(sh, box):
    log_dir = box.home / "custom-logs"
    log_dir.mkdir()
    log = log_dir / "bash.log"
    log.write_text("x" * 300000)
    code = f"{PRELUDE}_page_log_redirect\necho ui-log-ok"
    r = sh(code, env={"OMAKASE_LOG_DIR": str(log_dir)}).assert_rc(0)
    assert r.out == ""
    text = log.read_text()
    assert "ui-log-ok" in text
    assert len(text) < 262144 and not log.with_name("bash.log.trim").exists()
    assert not (box.state / "omakase" / "logs" / "bash.log").exists()
