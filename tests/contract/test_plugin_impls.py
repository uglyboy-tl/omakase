"""第一方插件的实现脚本：launcher / powermenu / 两个 toggle。

全部通过 `omakase plugin run <id>`（第一方插件随仓库分发，不需要先启用）。
`OMAKASE_DRY_RUN=1` 在沙盒里常开，所以 powermenu 误选第一项也不会真的关机。
"""

from __future__ import annotations

import pytest

from support.fakes import fake_rofi
from support.omakase import Sandbox


def sh_toggle(box: Sandbox, pid: str, arg: str):
    """toggle 型插件没有可执行的 `bin=`，只能直接问它的脚本。"""
    from support.omakase import run_unit

    return run_unit(box, f'bash "$OMAKASE_HOME/plugins/{pid}/toggle" {arg}')


def seed_theme(box: Sandbox, rel: str, width: int = 400):
    theme = box.config / rel
    theme.parent.mkdir(parents=True, exist_ok=True)
    theme.write_text(f"window {{ width: {width}px; }}\n")
    return theme


def rofi_answers(box: Sandbox, *answers: str) -> None:
    """假 rofi：按顺序返回预设行（空串 = Esc）。"""
    seed_theme(box, "rofi/plugins/launcher/launcher.rasi", 400)
    seed_theme(box, "rofi/plugins/powermenu/powermenu.rasi", 371)
    fake_rofi(box, answers=list(answers))


def test_launcher_shows_drun_with_popup_args(run, box: Sandbox, script):
    rofi_answers(box, "")
    run("plugin", "run", "launcher").assert_rc(0)
    call = next(call for call in box.called() if call.startswith("rofi"))
    assert "-show drun" in call, call
    theme = box.config / "rofi" / "plugins" / "launcher" / "launcher.rasi"
    assert f"-theme {theme}" in call, call


def popup_geometry_stubs(script, box: Sandbox) -> None:
    script("bspc", "printf '10\\n'\n")
    script(
        "xdotool",
        """case "$*" in
  *getmouselocation*) printf 'X=700\\nY=20\\nSCREEN=0\\n' ;;
  *getwindowgeometry*) printf 'WINDOW=1\\nX=10\\nY=5\\nWIDTH=3420\\nHEIGHT=36\\n' ;;
esac
""",
    )
    script("xrandr", "printf 'DP-0 connected 3440x1440+0+0\\n'\n")
    script("rofi", f'printf "rofi %s\\n" "$*" >> {box.calls}\n')


def test_popup_reads_theme_width_and_forwards_rofi_args(script, run, box: Sandbox):
    theme = seed_theme(box, "rofi/test.rasi", 500)
    popup_geometry_stubs(script, box)
    run(
        "ui-polybar-popup", str(theme), "--", "-dmenu", "-p", "hi", env={"DISPLAY": ":0"}
    ).assert_rc(0)
    call = next(call for call in box.called() if call.startswith("rofi"))
    assert f"-theme {theme}" in call, call
    assert (
        "-theme-str window { location: north west; anchor: north west; width: 500px; "
        "x-offset: 450px; y-offset: 46px; }" in call
    ), call
    assert "-monitor DP-0" in call, call
    assert call.endswith("-dmenu -p hi"), call

    run(
        "ui-polybar-popup",
        str(theme),
        "--width",
        "600",
        "--",
        "-dmenu",
        env={"DISPLAY": ":0"},
    ).assert_rc(0)
    call = [call for call in box.called() if call.startswith("rofi")][-1]
    assert "width: 600px; x-offset: 400px;" in call, call


def test_popup_without_display_still_launches_rofi(script, run, box: Sandbox):
    theme = seed_theme(box, "rofi/no-display.rasi", 400)
    script("rofi", f'printf "rofi %s\\n" "$*" >> {box.calls}\n')
    run("ui-polybar-popup", str(theme), "--", "-dmenu", env={"DISPLAY": ""}).assert_rc(0)
    call = next(call for call in box.called() if call.startswith("rofi"))
    assert call == f"rofi -theme {theme} -dmenu", call


@pytest.mark.parametrize(
    "theme_text,args,needle",
    [
        ("window { }\n", [], "读取不到宽度"),
        ("other { width: 400px; }\n", [], "读取不到宽度"),
        ("window { width: 400px; }\n", ["--width", "0"], "正整数"),
        ("window { width: 400px; }\n", ["--width", ""], "正整数"),
        ("window { width: 400px; }\n", ["--width", "0400"], None),
    ],
)
def test_popup_width_override_validation(
    script, run, box: Sandbox, theme_text: str, args: list[str], needle: str | None
):
    theme = seed_theme(box, "rofi/bad.rasi")
    theme.write_text(theme_text)
    script("rofi", f'printf "rofi %s\\n" "$*" >> {box.calls}\n')
    r = run("ui-polybar-popup", str(theme), *args, "--", "-dmenu", env={"DISPLAY": ""})
    if needle is None:
        r.assert_rc(0)
        call = next(call for call in box.called() if call.startswith("rofi"))
        assert call == f"rofi -theme {theme} -dmenu", call
        return
    r.assert_rc(1)
    assert needle in r.err, r
    assert not [call for call in box.called() if call.startswith("rofi")], box.called()


def test_calendar_passes_theme_and_treats_warning_esc_as_cancel(script, run, box: Sandbox):
    theme = seed_theme(box, "rofi/plugins/calendar/calendar.rasi", 440)
    script(
        "rofi",
        f'printf "rofi %s\\n" "$*" >> {box.calls}\nprintf "rofi warning: font\n" >&2\nexit 1\n',
    )
    run("plugin", "run", "calendar").assert_rc(0)
    call = next(call for call in box.called() if call.startswith("rofi"))
    assert f"-theme {theme}" in call, call
    assert "-theme-str listview { lines:" in call, call


def test_calendar_reports_popup_error(run, box: Sandbox):
    r = run("plugin", "run", "calendar")
    r.assert_rc(1)
    # 主题文件不存在时 popup 直接把原因写到 stderr，calendar 不得当 Esc 吞掉
    assert "读取不到宽度" in r.err, r


def test_launcher_passes_extra_args_through(run, box: Sandbox, script):
    rofi_answers(box, "")
    run("plugin", "run", "launcher", "-dump").assert_rc(0)
    assert any("-dump" in call for call in box.called()), box.called()


# --- 免打扰 ---------------------------------------------------------------


def dunstctl_stub(script, box: Sandbox, *, paused: bool = False) -> None:
    state = box.home / "dunst.paused"
    state.write_text("true" if paused else "false")
    script(
        "dunstctl",
        f"""case "$1" in
  is-paused) cat {state} ;;
  set-paused) printf '%s' "$2" > {state} ;;
esac
printf 'dunstctl %s\\n' "$*" >> {box.calls}
""",
    )


def test_dunst_pause_requires(script, run, box: Sandbox):
    dunstctl_stub(script, box)
    # toggle 型插件没有 bin=，`plugin run` 会拒绝；依赖声明用 toggle 列表面板之外的直调
    r = sh_toggle(box, "dunst-pause", "requires")
    assert r.out.strip() == "dunstctl", r


def test_dunst_pause_on_then_off(script, run, box: Sandbox):
    dunstctl_stub(script, box)
    run("plugin", "toggle", "dunst-pause", "1").assert_rc(0)
    assert (box.home / "dunst.paused").read_text() == "true"
    run("plugin", "toggle", "dunst-pause", "0").assert_rc(0)
    calls = box.called()
    assert "dunstctl close-all" in calls, calls
    assert (box.home / "dunst.paused").read_text() == "false"


def test_dunst_resume_does_not_close_notifications_when_not_paused(script, run, box: Sandbox):
    """恢复时只在确实暂停过才丢弃积压，否则会误关正在显示的通知。"""
    dunstctl_stub(script, box, paused=False)
    run("plugin", "toggle", "dunst-pause", "0").assert_rc(0)
    assert "dunstctl close-all" not in box.called(), box.called()


# --- Polybar 悬浮 ---------------------------------------------------------


def float_stubs(script, box: Sandbox) -> None:
    script("xdotool", f'printf "123\\n"\nprintf "xdotool %s\\n" "$*" >> {box.calls}\n')
    script("xprop", f'printf "xprop %s\\n" "$*" >> {box.calls}\n')
    script("pkill", f'printf "pkill %s\\n" "$*" >> {box.calls}\n')
    script("pgrep", "exit 0\n")  # picom 还活着，不触发「重新拉起」分支


def test_polybar_float_requires(script, box: Sandbox):
    float_stubs(script, box)
    r = sh_toggle(box, "polybar-float", "requires")
    assert "picom" in r.out and "xdotool" in r.out, r
    assert "xprop" not in r.out, "xprop 是 core 依赖，插件不再重复声明"


def test_polybar_float_sets_and_removes_property(script, run, box: Sandbox):
    float_stubs(script, box)
    run("plugin", "toggle", "polybar-float", "1", env={"DISPLAY": ":0"}).assert_rc(0)
    calls = box.called()
    assert "xprop -id 123 -f _POLYBAR_FLOAT 32c -set _POLYBAR_FLOAT 1" in calls, calls
    assert "pkill -USR1 -x picom" in calls, calls

    run("plugin", "toggle", "polybar-float", "0", env={"DISPLAY": ":0"}).assert_rc(0)
    calls = box.called()
    assert "xprop -id 123 -remove _POLYBAR_FLOAT" in calls, calls


# --- 屏幕常亮 -------------------------------------------------------------


def dbus_screen_saver_stub(script, box: Sandbox, *, owned: bool = True, cookie: str = "7") -> None:
    """假 dbus-send：NameHasOwner 按 owned 回，Inhibit 回 cookie，调用都记进 calls。"""
    owner_reply = (
        '  *NameHasOwner*org.freedesktop.ScreenSaver*) echo "   boolean true" ;;\n'
        if owned
        else '  *NameHasOwner*) echo "   boolean false" ;;\n'
    )
    script(
        "dbus-send",
        f"""printf 'dbus-send %s\\n' "$*" >> {box.calls}
case "$*" in
{owner_reply}  *UnInhibit*) ;;
  *Inhibit*) printf 'uint32 {cookie}\\n' ;;
esac
""",
    )


def test_stay_awake_requires(box: Sandbox):
    r = sh_toggle(box, "stay-awake", "requires")
    assert r.out.strip() == "dbus-send", r


def test_stay_awake_inhibit_then_release(script, run, box: Sandbox):
    script("pgrep", "exit 1\n")  # 没有 xscreensaver：走 D-Bus
    dbus_screen_saver_stub(script, box)
    cookie = box.run / "omakase-stay-awake.cookie"
    run("plugin", "toggle", "stay-awake", "1").assert_rc(0)
    assert cookie.read_text().strip() == "7"
    calls = box.called()
    assert any("org.freedesktop.ScreenSaver.Inhibit" in c for c in calls), calls

    run("plugin", "toggle", "stay-awake", "0").assert_rc(0)
    assert not cookie.exists()
    calls = box.called()
    assert any("UnInhibit" in c and "uint32:7" in c for c in calls), calls


def test_stay_awake_releases_stale_cookie_before_inhibiting(script, run, box: Sandbox):
    """重复开启（登录重放）先释放旧 cookie，避免留下没人管的抑制。"""
    script("pgrep", "exit 1\n")
    dbus_screen_saver_stub(script, box, cookie="9")
    (box.run / "omakase-stay-awake.cookie").write_text("3\n")
    run("plugin", "toggle", "stay-awake", "1").assert_rc(0)
    about = [c for c in box.called() if "org.freedesktop.ScreenSaver." in c]
    assert "UnInhibit" in about[0] and "uint32:3" in about[0], about
    assert "Inhibit" in about[1], about
    assert (box.run / "omakase-stay-awake.cookie").read_text().strip() == "9"


def test_stay_awake_reports_when_service_missing(script, run, box: Sandbox):
    script("pgrep", "exit 1\n")
    dbus_screen_saver_stub(script, box, owned=False)
    r = run("plugin", "toggle", "stay-awake", "1")
    assert r.rc != 0
    assert "没有屏保服务" in r.err, r
    assert not (box.state / "omakase" / "plugins" / "stay-awake.toggle").exists()


# --- 电源菜单 -------------------------------------------------------------


def test_powermenu_help_and_unknown_arg(run, box: Sandbox):
    r = run("plugin", "run", "powermenu", "-h").assert_rc(0)
    assert "用法" in r.out, r
    run("plugin", "run", "powermenu", "--bogus").assert_rc(1)


@pytest.mark.parametrize(
    "choice,expected",
    [
        ("0", "[dry-run] poweroff"),
        ("1", "[dry-run] reboot"),
        # 高级菜单的第一项（默认 lock）——第二次 rofi 调用回答 0
        ("2", "[dry-run] lock"),
    ],
)
def test_powermenu_dry_run_actions(run, box: Sandbox, script, choice: str, expected: str):
    rofi_answers(box, choice, "0")
    r = run("plugin", "run", "powermenu", env={"DISPLAY": ":0"}).assert_rc(0)
    assert expected in r.err, r


def test_powermenu_confirm_can_cancel(run, box: Sandbox, script):
    """-c 时多问一次；答「否」就什么都不做。"""
    rofi_answers(box, "0", "否")
    r = run("plugin", "run", "powermenu", "-c", env={"DISPLAY": ":0"})
    assert "[dry-run]" not in r.err, r


def test_powermenu_out_of_range_index_is_ignored(run, box: Sandbox, script):
    rofi_answers(box, "9")
    r = run("plugin", "run", "powermenu", env={"DISPLAY": ":0"}).assert_rc(0)
    assert "[dry-run]" not in r.err, r


def test_powermenu_escape_exits_cleanly(run, box: Sandbox, script):
    """rofi 返回非 0（Esc / 点到窗口外）：菜单退出，不报错。"""
    seed_theme(box, "rofi/plugins/powermenu/powermenu.rasi", 371)
    script("rofi", "exit 1\n")
    run("plugin", "run", "powermenu", env={"DISPLAY": ":0"}).assert_rc(0)
