"""第一方插件的实现脚本：launcher / powermenu / 蓝牙与 Wi-Fi 等的 toggle。

全部通过 `omakase plugin run <id>`（第一方插件随仓库分发，不需要先启用）。
`OMAKASE_DRY_RUN=1` 在沙盒里常开，所以 powermenu 误选第一项也不会真的关机。
"""

from __future__ import annotations

import time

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
  *getmouselocation*) printf 'X=700\\nY=20\\nSCREEN=0\\nWINDOW=1\\n' ;;
  *getwindowgeometry*) printf 'WINDOW=1\\nX=10\\nY=5\\nWIDTH=3420\\nHEIGHT=36\\n' ;;
esac
""",
    )
    script("xrandr", "printf 'DP-0 connected 3440x1440+0+0\\n'\n")
    script("rofi", f'printf "rofi %s\\n" "$*" >> {box.calls}\n')


def test_popup_reads_theme_width_and_forwards_rofi_args(script, run, box: Sandbox):
    theme = seed_theme(box, "rofi/test.rasi", 500)
    popup_geometry_stubs(script, box)
    run("ui-popup", str(theme), "--", "-dmenu", "-p", "hi", env={"DISPLAY": ":0"}).assert_rc(0)
    call = next(call for call in box.called() if call.startswith("rofi"))
    assert f"-theme {theme}" in call, call
    assert (
        "-theme-str window { location: north west; anchor: north west; width: 500px; "
        "x-offset: 450px; y-offset: 46px; }" in call
    ), call
    assert "-monitor DP-0" in call, call
    assert call.endswith("-dmenu -p hi"), call

    run(
        "ui-popup",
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
    run("ui-popup", str(theme), "--", "-dmenu", env={"DISPLAY": ""}).assert_rc(0)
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
    r = run("ui-popup", str(theme), *args, "--", "-dmenu", env={"DISPLAY": ""})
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
    assert r.out.strip() == "dbus-send @status", r


def test_stay_awake_status_reports_runtime_inhibitor(script, run, box: Sandbox):
    script("pgrep", "exit 1\n")
    dbus_screen_saver_stub(script, box)
    cookie = box.run / "omakase-stay-awake.cookie"
    assert run("power", "screensaver", "--stay-awake", "status").assert_rc(0).out.strip() == "0"
    run("plugin", "toggle", "stay-awake", "1").assert_rc(0)
    assert cookie.exists()
    r = sh_toggle(box, "stay-awake", "status")
    assert r.rc == 0 and r.out.strip() == "1", r
    run("plugin", "toggle", "stay-awake", "0").assert_rc(0)
    assert run("power", "screensaver", "--stay-awake", "status").assert_rc(0).out.strip() == "0"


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


def test_stay_awake_settle_waits_for_screensaver_service(script, box: Sandbox):
    script("pgrep", "exit 1\n")
    count = box.root / "dbus-owner-count"
    script(
        "dbus-send",
        f"""case "$*" in
  *NameHasOwner*string:org.freedesktop.ScreenSaver*)
    n=$(cat {count} 2> /dev/null || echo 0)
    n=$((n + 1))
    printf '%s\n' "$n" > {count}
    if [ "$n" -ge 2 ]; then echo '   boolean true'; else echo '   boolean false'; fi ;;
  *NameHasOwner*) echo '   boolean false' ;;
  *Peer.Ping*) exit 0 ;;
  *Inhibit*) echo '   uint32 7' ;;
  *UnInhibit*) ;;
esac
""",
    )
    sh_toggle(box, "stay-awake", "1 settle").assert_rc(0)
    assert (box.run / "omakase-stay-awake.cookie").read_text().strip() == "7"


def test_stay_awake_reports_when_service_missing(script, run, box: Sandbox):
    script("pgrep", "exit 1\n")
    dbus_screen_saver_stub(script, box, owned=False)
    r = run("plugin", "toggle", "stay-awake", "1")
    assert r.rc != 0
    assert "没有屏保服务" in r.err, r
    assert not (box.state / "omakase" / "plugins" / "stay-awake.toggle").exists()
    assert not (box.state / "omakase" / "stay-awake").exists()
    assert not (box.run / "omakase-stay-awake.cookie").exists()


# --- 蓝牙适配器开关 -------------------------------------------------------


def bt_power_stub(script, box: Sandbox, *, powered: bool = False) -> None:
    state = box.home / "bt-powered"
    state.write_text("yes\n" if powered else "no\n")
    script(
        "bluetoothctl",
        f"""case "$*" in
  "power on") printf 'yes\\n' > {state} ;;
  "power off") printf 'no\\n' > {state} ;;
  "show") printf 'Controller X\\n\\tPowered: %s\\n' "$(cat {state})" ;;
*)
  exit 1
  ;;
esac
"""
        f"printf 'bluetoothctl %s\\n' \"$*\" >> {box.calls}\n",
    )


def test_bluetooth_toggle_requires(script, run, box: Sandbox):
    r = sh_toggle(box, "bluetooth", "requires")
    assert r.out.strip() == "bluetoothctl @status", r
    info = run("plugin", "info", "bluetooth").assert_rc(0).out
    assert "真实状态" in info, info


def test_bluetooth_toggle_powers_on_and_off(script, run, box: Sandbox):
    bt_power_stub(script, box)
    run("plugin", "toggle", "bluetooth", "1").assert_rc(0)
    assert (box.home / "bt-powered").read_text().strip() == "yes"
    run("plugin", "toggle", "bluetooth", "0").assert_rc(0)
    assert (box.home / "bt-powered").read_text().strip() == "no"
    calls = [c for c in box.called() if c.startswith("bluetoothctl")]
    assert "bluetoothctl power on" in calls and "bluetoothctl power off" in calls, calls


def test_bluetooth_toggle_fails_when_not_powered(script, run, box: Sandbox):
    script("bluetoothctl", "case \"$*\" in show) printf 'Powered: no\\n' ;; esac\n")
    r = run("plugin", "toggle", "bluetooth", "1")
    assert r.rc == 1
    assert "无法切换" in r.err, r
    assert not (box.state / "omakase" / "plugins" / "bluetooth.toggle").exists()


def wait_toggle_state(box: Sandbox, pid: str, expected: str) -> None:
    path = box.state / "omakase" / "plugins" / f"{pid}.toggle"
    deadline = time.monotonic() + 2
    while time.monotonic() < deadline:
        if path.exists() and path.read_text().strip() == expected:
            return
        time.sleep(0.02)
    raise AssertionError(
        f"{path} 未同步为 {expected}：{path.read_text() if path.exists() else '缺失'}"
    )


def test_bluetooth_toggle_syncs_real_status_in_background(script, run, box: Sandbox):
    bt_power_stub(script, box, powered=True)
    listed = run("plugin", "menu", "--toggles").assert_rc(0).out_lines
    assert "bluetooth\t蓝牙\t0" in listed, listed
    wait_toggle_state(box, "bluetooth", "1")
    listed = run("plugin", "menu", "--toggles").assert_rc(0).out_lines
    assert "bluetooth\t蓝牙\t1" in listed, listed


def test_bluetooth_toggle_flips_stored_state_not_hardware(script, run, box: Sandbox):
    bt_power_stub(script, box, powered=True)
    state = box.state / "omakase" / "plugins" / "bluetooth.toggle"
    state.parent.mkdir(parents=True)
    state.write_text("0\n")
    run("plugin", "toggle", "bluetooth").assert_rc(0)
    calls = [c for c in box.called() if c.startswith("bluetoothctl")]
    assert "bluetoothctl power on" in calls and "bluetoothctl power off" not in calls, calls
    assert state.read_text().strip() == "1"


# --- 无线网卡开关 ---------------------------------------------------------


def wifi_radio_stub(script, box: Sandbox, *, enabled: bool = False) -> None:
    state = box.home / "wifi-radio"
    state.write_text("enabled\n" if enabled else "disabled\n")
    script(
        "nmcli",
        f"""case "$*" in
  "radio wifi on") printf 'enabled\\n' > {state} ;;
  "radio wifi off") printf 'disabled\\n' > {state} ;;
  "radio wifi") cat {state} ;;
*)
  exit 1
  ;;
esac
"""
        f"printf 'nmcli %s\\n' \"$*\" >> {box.calls}\n",
    )
    script("wpa_cli", "exit 0\n")


def test_wifi_toggle_requires(script, box: Sandbox):
    r = sh_toggle(box, "wifi", "requires")
    assert r.out.strip() == "nmcli wpa_cli @status", r


def test_wifi_toggle_turns_radio_on_and_off(script, run, box: Sandbox):
    wifi_radio_stub(script, box)
    run("plugin", "toggle", "wifi", "1").assert_rc(0)
    assert (box.home / "wifi-radio").read_text().strip() == "enabled"
    run("plugin", "toggle", "wifi", "0").assert_rc(0)
    assert (box.home / "wifi-radio").read_text().strip() == "disabled"
    calls = [c for c in box.called() if c.startswith("nmcli")]
    assert "nmcli radio wifi on" in calls and "nmcli radio wifi off" in calls, calls


def test_wifi_toggle_fails_when_radio_stays_disabled(script, run, box: Sandbox):
    script("nmcli", 'case "$*" in "radio wifi") printf \'disabled\\n\' ;; esac\n')
    script("wpa_cli", "exit 0\n")
    r = run("plugin", "toggle", "wifi", "1")
    assert r.rc == 1
    assert "无法切换" in r.err, r
    assert not (box.state / "omakase" / "plugins" / "wifi.toggle").exists()


def test_wifi_toggle_syncs_real_status_in_background(script, run, box: Sandbox):
    wifi_radio_stub(script, box, enabled=True)
    listed = run("plugin", "menu", "--toggles").assert_rc(0).out_lines
    assert "wifi\t无线网络\t0" in listed, listed
    wait_toggle_state(box, "wifi", "1")
    listed = run("plugin", "menu", "--toggles").assert_rc(0).out_lines
    assert "wifi\t无线网络\t1" in listed, listed


def test_wifi_toggle_flips_stored_state_not_hardware(script, run, box: Sandbox):
    wifi_radio_stub(script, box, enabled=True)
    state = box.state / "omakase" / "plugins" / "wifi.toggle"
    state.parent.mkdir(parents=True)
    state.write_text("0\n")
    run("plugin", "toggle", "wifi").assert_rc(0)
    calls = [c for c in box.called() if c.startswith("nmcli")]
    assert "nmcli radio wifi on" in calls and "nmcli radio wifi off" not in calls, calls
    assert state.read_text().strip() == "1"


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


def test_powermenu_win_checks_passwordless_sudo(run, box: Sandbox, script):
    """重启到 Windows 只在运行时检查免密 sudo 权限，失败时明确通知。"""
    rofi_answers(box, "2", "0")
    box.write_conf("powermenu_advanced=win\n")
    script("sudo", "exit 1\n")
    r = run(
        "plugin",
        "run",
        "powermenu",
        env={"DISPLAY": ":0", "OMAKASE_DRY_RUN": "0"},
    ).assert_rc(0)
    assert "重启到 Windows" in r.err, r
    notify = [c for c in box.called() if c.startswith("notify-send")]
    assert notify and "重启到 Windows" in notify[-1] and "sudo" in notify[-1], notify
