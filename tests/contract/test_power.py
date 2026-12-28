"""电源动作与屏保服务：dry-run 不动手、动作到命令的映射、D-Bus 后端选择。

后端全部是 stub：这套用例永远不该真的关机或注销。
"""

from __future__ import annotations

import pytest

from support.omakase import Sandbox

ACTIONS = ["shutdown", "reboot", "bios", "suspend", "hibernate", "logout", "lock"]


@pytest.mark.parametrize("action", ACTIONS)
def test_dry_run_only_prints(run, box: Sandbox, action: str):
    r = run("power", action, env={"OMAKASE_DRY_RUN": "1"}).assert_rc(0)
    assert r.err.strip() == f"[dry-run] power {action}", r
    assert box.called() == [], f"dry-run 不该调用任何命令：{box.called()}"


@pytest.mark.parametrize(
    "action,expected",
    [
        ("shutdown", "systemctl poweroff"),
        ("reboot", "systemctl reboot"),
        ("suspend", "systemctl suspend"),
        ("hibernate", "systemctl hibernate"),
        ("bios", "systemctl reboot --firmware-setup"),
    ],
)
def test_action_mapping(run, box: Sandbox, action: str, expected: str):
    run("power", action, env={"OMAKASE_DRY_RUN": "0"}).assert_rc(0)
    assert expected in " | ".join(box.called()), box.called()


def test_logout_prefers_logind_session(run, box: Sandbox):
    env = {"OMAKASE_DRY_RUN": "0", "XDG_SESSION_ID": "7"}
    run("power", "logout", env=env).assert_rc(0)
    assert "loginctl terminate-session 7" in " | ".join(box.called()), box.called()


def test_logout_protocol(sh, box: Sandbox):
    r = sh("import sys/logout\nsys_logout_available", env={"XDG_SESSION_ID": "7"}).assert_rc(0)
    sh("import sys/logout\nsys_logout_available").assert_rc(1)
    r = sh("import sys/logout\nsys_logout_doctor", env={"XDG_SESSION_ID": "7"}).assert_rc(0)
    assert "check\tok\t注销可用（会话 7" in r.out, r
    r = sh("import sys/logout\nsys_logout_doctor").assert_rc(0)
    assert "check\tnote\t无法确定当前登录会话" in r.out, r
    env = {**box.bare_env("loginctl"), "XDG_SESSION_ID": "7"}
    r = sh("import sys/logout\nsys_logout_doctor", env=env).assert_rc(0)
    assert "check\tbad\t缺少 loginctl" in r.out, r
    sh("import sys/logout\nsys_logout_available", env=env).assert_rc(1)


@pytest.mark.parametrize(
    "argv,rc",
    [
        (("power", "nope"), 1),
        (("power", "shutdown", "extra"), 1),
        (("power", "--help"), 0),
        (("power", "screensaver", "--bogus"), 1),
    ],
)
def test_power_cli_arguments(run, argv: tuple[str, ...], rc: int):
    run(*argv).assert_rc(rc)


def test_locker_choices_lists_installed_presets(run, box: Sandbox):
    env = {**box.bare_env(), "DISPLAY": ":0"}
    box.stub("slock")
    box.stub("xsecurelock")
    r = run("sys-backend", "--list", "locker", env=env).assert_rc(0)
    assert r.out_lines == ["auto（当前：slock）", "slock", "xsecurelock", "none"], r


def test_dry_run_flag_on_subcommand(run):
    r = run("power", "shutdown", "--dry-run", env={"OMAKASE_DRY_RUN": "0"}).assert_rc(0)
    assert r.err.strip() == "[dry-run] power shutdown", r


# --- 屏保：D-Bus 后端 ---------------------------------------------------------

TARGETS = [
    "org.freedesktop.ScreenSaver",
    "org.cinnamon.ScreenSaver",
    "org.gnome.ScreenSaver",
    "org.mate.ScreenSaver",
    "org.xfce.ScreenSaver",
]

START_METHOD = {"org.freedesktop.ScreenSaver": "Activate"}
STOP_METHOD = {"org.freedesktop.ScreenSaver": "SimulateUserActivity"}


def fake_dbus(
    script, box: Sandbox, *, active_name: str = "", idle: int = 12, active: bool = True
) -> None:
    """NameHasOwner 只对 active_name 回 true，其余调用记进 dbus.log。"""
    owned = (
        f"*string:{active_name}*) echo '   boolean true'"
        if active_name
        else "nomatch) echo '   boolean true'"
    )
    body = f"""
printf '%s\\n' "$*" >> {box.home}/dbus.log
case "$*" in
  *NameHasOwner*)
    case "$*" in
      {owned} ;;
      *) echo '   boolean false' ;;
    esac ;;
  *GetActiveTime*) echo '   uint32 {idle}' ;;
  *GetActive*) echo '   boolean {"true" if active else "false"}' ;;
  *UnInhibit*) ;;
  *Inhibit*) echo '   uint32 9' ;;
esac
"""
    script("dbus-send", body)


def test_no_screensaver_service(script, run, box: Sandbox):
    script("pgrep", "exit 1\n")
    fake_dbus(script, box)
    run("power", "screensaver", "--needed").assert_rc(0)
    run("power", "screensaver", "--status").assert_rc(1)


def test_status_reports_service_and_idle(script, run, box: Sandbox):
    script("pgrep", "exit 1\n")
    fake_dbus(script, box, active_name="org.freedesktop.ScreenSaver")
    r = run("power", "screensaver", "--status").assert_rc(0)
    assert "org.freedesktop.ScreenSaver，屏保已激活 12 秒" in r.out, r


@pytest.mark.parametrize("target", TARGETS)
def test_status_works_on_any_dbus_target(script, run, box: Sandbox, target: str):
    script("pgrep", "exit 1\n")
    fake_dbus(script, box, active_name=target)
    r = run("power", "screensaver", "--status").assert_rc(0)
    assert "屏保已激活 12 秒" in r.out, r


def test_status_reports_inactive(script, run, box: Sandbox):
    script("pgrep", "exit 1\n")
    fake_dbus(script, box, active_name="org.freedesktop.ScreenSaver", active=False)
    r = run("power", "screensaver", "--status").assert_rc(0)
    assert "未激活" in r.out, r


@pytest.mark.parametrize("target", TARGETS)
@pytest.mark.parametrize("flag", ["--start", "--lock", "--stop"])
def test_dbus_method_per_target(script, run, box: Sandbox, target: str, flag: str):
    script("pgrep", "exit 1\n")
    fake_dbus(script, box, active_name=target)
    expected = {
        "--start": START_METHOD.get(target, "SetActive boolean:true"),
        "--lock": "Lock",
        "--stop": STOP_METHOD.get(target, "SetActive boolean:false"),
    }[flag]
    run("power", "screensaver", flag).assert_rc(0)
    log = box.home / "dbus.log"
    assert f".{expected}" in log.read_text(), log.read_text()


def test_needed_sees_running_service(script, run, box: Sandbox):
    script("pgrep", "exit 1\n")
    fake_dbus(script, box, active_name="org.freedesktop.ScreenSaver")
    run("power", "screensaver", "--needed").assert_rc(1)


def test_xscreensaver_takes_precedence(script, run, box: Sandbox):
    script("pgrep", "exit 0\n")
    script("xscreensaver-command", f'printf "%s\\n" "$*" >> {box.home}/xsc.log\n')
    run("power", "screensaver", "--needed").assert_rc(1)
    for flag, expected in (
        ("--start", "-activate"),
        ("--lock", "-lock"),
        ("--stop", "-deactivate"),
    ):
        log = box.home / "xsc.log"
        log.unlink(missing_ok=True)
        run("power", "screensaver", flag).assert_rc(0)
        assert log.read_text().strip() == expected, log.read_text()


def test_lock_falls_back_to_screensaver_service(script, run, box: Sandbox):
    script("pgrep", "exit 1\n")
    fake_dbus(script, box, active_name="org.freedesktop.ScreenSaver")
    run("power", "lock", env={"OMAKASE_DRY_RUN": "0"}).assert_rc(0)
    assert "org.freedesktop.ScreenSaver.Lock" in (box.home / "dbus.log").read_text()


@pytest.mark.parametrize("target", TARGETS)
def test_inhibit_and_uninhibit_on_any_dbus_target(script, run, box: Sandbox, target: str):
    script("pgrep", "exit 1\n")
    fake_dbus(script, box, active_name=target)
    r = run("power", "screensaver", "--inhibit").assert_rc(0)
    assert r.out.strip() == "9", r
    run("power", "screensaver", "--uninhibit", "9").assert_rc(0)
    log = (box.home / "dbus.log").read_text()
    assert f"{target}.Inhibit" in log, log
    assert f"{target}.UnInhibit" in log, log


def test_inhibit_unsupported_by_xscreensaver(script, run, box: Sandbox):
    script("pgrep", "exit 0\n")
    script("xscreensaver-command", "exit 0\n")
    r = run("power", "screensaver", "--inhibit")
    assert r.rc == 1
    assert "xscreensaver 不支持抑制" in r.err, r


def test_uninhibit_without_service_succeeds(script, run, box: Sandbox):
    script("pgrep", "exit 1\n")
    fake_dbus(script, box)
    run("power", "screensaver", "--uninhibit", "9").assert_rc(0)


def test_uninhibit_rejects_non_numeric_cookie(script, run, box: Sandbox):
    script("pgrep", "exit 1\n")
    fake_dbus(script, box, active_name="org.freedesktop.ScreenSaver")
    r = run("power", "screensaver", "--uninhibit", "abc")
    assert r.rc == 1
    assert "无效的 cookie" in r.err, r


def test_freedesktop_falls_back_to_kde_object_path(script, run, box: Sandbox):
    script("pgrep", "exit 1\n")
    script(
        "dbus-send",
        f"""printf '%s\\n' "$*" >> {box.home}/dbus.log
case "$*" in
  *NameHasOwner*) echo '   boolean true' ;;
  *Peer.Ping*)
    case "$*" in
      *"/org/freedesktop/ScreenSaver"*) exit 1 ;;
    esac ;;
esac
""",
    )
    run("power", "screensaver", "--lock").assert_rc(0)
    log = (box.home / "dbus.log").read_text()
    assert "/ScreenSaver org.freedesktop.ScreenSaver.Lock" in log, log


def test_suspend_locks_before_sleep_when_locker_configured(script, run, box: Sandbox):
    box.write_conf("locker_backend=i3lock\n")
    box.stub("i3lock")
    script("pgrep", "exit 1\n")
    fake_dbus(script, box, active_name="org.freedesktop.ScreenSaver")
    run("power", "suspend", env={"OMAKASE_DRY_RUN": "0"}).assert_rc(0)
    assert "org.freedesktop.ScreenSaver.Lock" in (box.home / "dbus.log").read_text()
    calls = box.called()
    sleep_at = next(i for i, c in enumerate(calls) if c.startswith("sleep 0.3"))
    suspend_at = next(i for i, c in enumerate(calls) if c.startswith("systemctl suspend"))
    assert sleep_at < suspend_at, calls


def test_stay_awake_saves_state_and_restores_after_service_restart(script, run, box: Sandbox):
    script("pgrep", "exit 1\n")
    fake_dbus(script, box, active_name="org.freedesktop.ScreenSaver")
    state = box.state / "omakase" / "stay-awake"
    cookie = box.run / "omakase-stay-awake.cookie"

    run("power", "screensaver", "--stay-awake", "on").assert_rc(0)
    assert state.read_text().strip() == "1"
    assert cookie.read_text().strip() == "9"

    # 模拟服务重启：旧进程的抑制和 cookie 已失效
    cookie.unlink()
    run("power", "screensaver", "--stay-awake", "restore").assert_rc(0)
    assert cookie.read_text().strip() == "9"
    calls = (box.home / "dbus.log").read_text()
    assert "org.freedesktop.ScreenSaver.Inhibit" in calls, calls

    run("power", "screensaver", "--stay-awake", "off").assert_rc(0)
    assert not state.exists()
    assert not cookie.exists()
    calls = (box.home / "dbus.log").read_text()
    assert "UnInhibit" in calls and "uint32:9" in calls, calls


def test_stay_awake_on_is_idempotent_when_state_and_cookie_present(script, run, box: Sandbox):
    script("pgrep", "exit 1\n")
    fake_dbus(script, box, active_name="org.freedesktop.ScreenSaver")
    run("power", "screensaver", "--stay-awake", "on").assert_rc(0)
    before = (box.home / "dbus.log").read_text()
    run("power", "screensaver", "--stay-awake", "on").assert_rc(0)
    assert (box.home / "dbus.log").read_text() == before, "已开且持有抑制时 on 应幂等跳过"


def test_stay_awake_status_reports_inhibitor(script, run, box: Sandbox):
    script("pgrep", "exit 1\n")
    fake_dbus(script, box, active_name="org.freedesktop.ScreenSaver")
    assert run("power", "screensaver", "--stay-awake", "status").assert_rc(0).out.strip() == "0"
    run("power", "screensaver", "--stay-awake", "on").assert_rc(0)
    assert run("power", "screensaver", "--stay-awake", "status").assert_rc(0).out.strip() == "1"
    run("power", "screensaver", "--stay-awake", "off").assert_rc(0)
    assert run("power", "screensaver", "--stay-awake", "status").assert_rc(0).out.strip() == "0"


def test_stay_awake_restore_without_state_clears_stale_cookie(script, run, box: Sandbox):
    script("pgrep", "exit 1\n")
    fake_dbus(script, box, active_name="org.freedesktop.ScreenSaver")
    cookie = box.run / "omakase-stay-awake.cookie"
    cookie.write_text("3\n")
    run("power", "screensaver", "--stay-awake", "restore").assert_rc(0)
    assert not cookie.exists()
    # 旧 cookie 可能撞上新服务的 cookie 计数器，restore 只清本地文件，不调 UnInhibit
    assert not (box.home / "dbus.log").exists()


def test_stay_awake_off_keeps_cookie_when_uninhibit_fails(script, run, box: Sandbox):
    script("pgrep", "exit 1\n")
    script(
        "dbus-send",
        f"""printf '%s\\n' "$*" >> {box.home}/dbus.log
case "$*" in
  *NameHasOwner*string:org.freedesktop.ScreenSaver*) echo '   boolean true' ;;
  *NameHasOwner*) echo '   boolean false' ;;
  *Peer.Ping*) exit 0 ;;
  *UnInhibit*) exit 1 ;;
  *Inhibit*) echo '   uint32 9' ;;
esac
""",
    )
    state = box.state / "omakase" / "stay-awake"
    state.parent.mkdir(parents=True, exist_ok=True)
    state.write_text("1\n")
    cookie = box.run / "omakase-stay-awake.cookie"
    cookie.write_text("3\n")
    r = run("power", "screensaver", "--stay-awake", "off")
    assert r.rc == 1
    assert state.exists() and cookie.exists()


def test_stay_awake_rejects_bad_action(run):
    r = run("power", "screensaver", "--stay-awake", "bogus")
    assert r.rc == 1
    assert "未知的屏幕常亮动作" in r.err, r


def test_session_replays_toggles_after_screensaver_unit(repo):
    session = (repo / "services/session/omakase-session.service").read_text()
    saver = (repo / "services/screensaver/omakase-screensaver.service").read_text()
    assert "After=omakase-screensaver.service" in session
    assert "After=omakase-session.service" not in saver
    assert "ExecStartPost=-%h/.local/bin/omakase power screensaver --stay-awake restore" in saver
    assert "plugin toggle --apply stay-awake" not in saver
