"""lib/sys-screensaver/service.py：活动窗口全屏检测与 Saver.tick 的全屏门控。"""

from __future__ import annotations

import importlib.util
import sys
import types
from types import SimpleNamespace

import pytest

from support.omakase import REPO_ROOT


@pytest.fixture
def svc(tmp_path):
    path = REPO_ROOT / "lib" / "sys-screensaver" / "service.py"
    spec = importlib.util.spec_from_file_location("omakase_screensaver_service", path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    # 单测不往真实 screensaver.log 写（默认值指向用户 state 目录）
    mod.LOG = tmp_path / "screensaver.log"
    return mod


def _proc(stdout: str, rc: int = 0):
    return SimpleNamespace(stdout=stdout, returncode=rc)


def test_fullscreen_parses_active_window(svc, monkeypatch):
    calls: list[list[str]] = []

    def fake_run(cmd, **kwargs):
        calls.append(list(cmd))
        if "_NET_ACTIVE_WINDOW" in cmd:
            return _proc("_NET_ACTIVE_WINDOW(WINDOW): window id # 0x3a00007\n")
        return _proc("_NET_WM_STATE(ATOM) = _NET_WM_STATE_FULLSCREEN, _NET_WM_STATE_FOCUSED\n")

    monkeypatch.setattr(svc, "run", fake_run)
    assert svc.active_window_fullscreen() is True
    assert calls[1] == ["xprop", "-id", "0x3a00007", "_NET_WM_STATE"]


def test_not_fullscreen_when_state_lacks_fullscreen(svc, monkeypatch):
    def fake_run(cmd, **kwargs):
        if "_NET_ACTIVE_WINDOW" in cmd:
            return _proc("window id # 0x1a00003\n")
        return _proc("_NET_WM_STATE(ATOM) = _NET_WM_STATE_MAXIMIZED_VERT\n")

    monkeypatch.setattr(svc, "run", fake_run)
    assert svc.active_window_fullscreen() is False


def test_no_fullscreen_without_active_window(svc, monkeypatch):
    calls: list[list[str]] = []

    def fake_run(cmd, **kwargs):
        calls.append(list(cmd))
        return _proc("_NET_ACTIVE_WINDOW(WINDOW): window id # 0x0\n")

    monkeypatch.setattr(svc, "run", fake_run)
    assert svc.active_window_fullscreen() is False
    assert len(calls) == 1


def test_no_fullscreen_without_xprop(svc, monkeypatch):
    monkeypatch.setattr(svc, "run", lambda *a, **k: None)
    assert svc.active_window_fullscreen() is False


def _saver(svc, monkeypatch, timeout: int = 300):
    monkeypatch.setattr(svc, "idle_available", lambda: True)
    monkeypatch.setattr(svc.shutil, "which", lambda name: None)  # 用 BlankDisplay，不碰 feh
    monkeypatch.setattr(svc, "xset", lambda *a: None)
    monkeypatch.setattr(svc, "default_images_dir", lambda: "/unused")
    return svc.Saver({"screensaver_idle_seconds": str(timeout)})


def test_tick_skips_screensaver_when_fullscreen(svc, monkeypatch):
    saver = _saver(svc, monkeypatch)
    monkeypatch.setattr(svc, "idle_seconds", lambda: 400.0)
    monkeypatch.setattr(svc, "active_window_fullscreen", lambda: True)
    saver.tick()
    assert saver.active is False

    monkeypatch.setattr(svc, "active_window_fullscreen", lambda: False)
    saver.tick()
    assert saver.active is True


def test_tick_does_not_probe_fullscreen_before_timeout(svc, monkeypatch):
    saver = _saver(svc, monkeypatch)
    monkeypatch.setattr(svc, "idle_seconds", lambda: 10.0)

    def boom():
        raise AssertionError("没到空闲阈值不该查全屏")

    monkeypatch.setattr(svc, "active_window_fullscreen", boom)
    saver.tick()
    assert saver.active is False


def test_manual_activation_ignores_fullscreen(svc, monkeypatch):
    saver = _saver(svc, monkeypatch)
    saver.activate(forced=True)
    monkeypatch.setattr(svc, "idle_seconds", lambda: 400.0)
    monkeypatch.setattr(svc, "active_window_fullscreen", lambda: True)
    saver.tick()
    assert saver.active is True


def _check(svc, monkeypatch, *, feh: bool, idle: bool, cfg: dict[str, str]):
    monkeypatch.setattr(
        svc.shutil, "which", lambda name: f"/usr/bin/{name}" if name == "feh" and feh else None
    )
    monkeypatch.setattr(svc, "idle_available", lambda: idle)
    monkeypatch.setattr(svc, "conf", lambda *keys: {k: cfg.get(k, "") for k in keys})
    images = str(REPO_ROOT / "vendor/dynamic-wallpaper/images/aurora")
    monkeypatch.setattr(svc, "default_images_dir", lambda: images)
    return [line.split("\t", 1) for line in svc.check()]


def test_check_reports_featured_mode_and_images(svc, monkeypatch, tmp_path):
    (tmp_path / "a.jpg").write_text("x")
    lines = _check(svc, monkeypatch, feh=True, idle=True, cfg={"screensaver_dir": str(tmp_path)})
    assert ["ok", "feh + libXss：轮播图片"] in lines
    assert any(status == "ok" and "图源" in msg for status, msg in lines), lines


def test_check_flags_missing_idle_support(svc, monkeypatch):
    lines = _check(svc, monkeypatch, feh=True, idle=False, cfg={})
    assert any(status == "bad" and "缺 libXss" in msg for status, msg in lines), lines
    assert not any("缺 feh" in msg for _s, msg in lines), lines


def test_check_notes_blank_mode_without_feh(svc, monkeypatch):
    lines = _check(svc, monkeypatch, feh=False, idle=True, cfg={})
    assert any(status == "note" and "缺 feh" in msg for status, msg in lines), lines


def test_check_flags_missing_and_empty_image_dir(svc, monkeypatch, tmp_path):
    missing = tmp_path / "nope"
    lines = _check(svc, monkeypatch, feh=True, idle=True, cfg={"screensaver_dir": str(missing)})
    assert any(status == "bad" and "图源目录不存在" in msg for status, msg in lines), lines

    empty = tmp_path / "empty"
    empty.mkdir()
    lines = _check(svc, monkeypatch, feh=True, idle=True, cfg={"screensaver_dir": str(empty)})
    assert any(status == "bad" and "没有图片" in msg for status, msg in lines), lines


def test_check_flags_bad_locker_preset_and_lockless_cover(svc, monkeypatch):
    lines = _check(
        svc,
        monkeypatch,
        feh=True,
        idle=True,
        cfg={"locker_command": "@nope", "lock_idle_seconds": "60"},
    )
    assert any(status == "bad" and "预设 @nope 不存在" in msg for status, msg in lines), lines

    lines = _check(
        svc,
        monkeypatch,
        feh=True,
        idle=True,
        cfg={"locker_command": "@none", "lock_idle_seconds": "60"},
    )
    assert not any(status == "bad" for status, _ in lines), lines

    lines = _check(
        svc,
        monkeypatch,
        feh=True,
        idle=True,
        cfg={"locker_command": "", "lock_idle_seconds": "60"},
    )
    assert any(status == "note" and "无认证遮罩" in msg for status, msg in lines), lines


def _feh_saver(svc, monkeypatch, tmp_path):
    monkeypatch.setattr(svc, "idle_available", lambda: True)
    monkeypatch.setattr(svc.shutil, "which", lambda name: f"/usr/bin/{name}")
    monkeypatch.setattr(svc, "xset", lambda *a: None)
    monkeypatch.setattr(svc, "default_images_dir", lambda: str(tmp_path))
    return svc.Saver({"screensaver_idle_seconds": "300"})


def test_feh_start_failure_falls_back_to_blank(svc, monkeypatch, tmp_path):
    saver = _feh_saver(svc, monkeypatch, tmp_path)

    def boom(*a, **k):
        raise OSError("no feh")

    monkeypatch.setattr(svc.subprocess, "Popen", boom)
    saver.activate()
    assert saver.active is True
    assert saver.display.name == "blank"


def test_active_feh_death_switches_to_blank(svc, monkeypatch, tmp_path):
    saver = _feh_saver(svc, monkeypatch, tmp_path)
    assert saver.display.name == "feh"
    saver.active = True
    saver.display.proc = SimpleNamespace(poll=lambda: 1)  # 已退出
    monkeypatch.setattr(svc, "idle_seconds", lambda: 400.0)
    monkeypatch.setattr(svc, "active_window_fullscreen", lambda: False)
    saver.tick()
    assert saver.display.name == "blank"
    assert saver.active is True


def test_request_lock_is_not_reentrant(svc, monkeypatch):
    saver = _saver(svc, monkeypatch)
    started = []

    class FakePopen:
        def __init__(self, cmd, **kwargs):
            started.append(cmd)

        def poll(self):
            return None

    monkeypatch.setattr(svc.subprocess, "Popen", FakePopen)
    saver.locker = "i3lock -n"
    saver.request_lock()
    saver.request_lock()
    assert len(started) == 1
    assert saver.locked is True


def test_locker_exit_zero_unlocks(svc, monkeypatch):
    saver = _saver(svc, monkeypatch)
    monkeypatch.setattr(svc, "idle_seconds", lambda: 0.0)
    monkeypatch.setattr(svc.subprocess, "Popen", lambda *a, **k: SimpleNamespace(poll=lambda: 0))
    saver.locker = "true"
    saver.request_lock()
    saver.tick()
    assert saver.locked is False
    assert saver.lock_blocked is True
    assert saver.active is False


def test_locker_failure_falls_back_to_unauthenticated_cover(svc, monkeypatch):
    saver = _saver(svc, monkeypatch)
    monkeypatch.setattr(svc, "idle_seconds", lambda: 0.0)
    monkeypatch.setattr(svc, "run", lambda *a, **k: None)  # 失败通知不真的起 notify
    monkeypatch.setattr(svc.subprocess, "Popen", lambda *a, **k: SimpleNamespace(poll=lambda: 1))
    saver.locker = "false"
    saver.request_lock()
    saver.tick()
    assert saver.locked is False
    assert saver.lock_blocked is True
    assert saver.active is True
    assert saver.forced_at is not None


def test_no_locker_immediately_falls_back_to_cover(svc, monkeypatch):
    saver = _saver(svc, monkeypatch)
    saver.request_lock()
    assert saver.locked is False
    assert saver.active is True
    assert saver.forced_at is not None


def test_hide_keeps_x_screensaver_when_idle_unavailable(svc, monkeypatch):
    calls = []
    monkeypatch.setattr(svc, "idle_available", lambda: False)
    monkeypatch.setattr(svc, "xset", lambda *a: calls.append(a))
    saver = svc.Saver({})
    saver.deactivate()
    assert ("s", "reset") in calls
    assert ("s", "off") not in calls


def test_default_images_asks_wallpaper_module(svc, monkeypatch):
    calls = []

    def fake_run(cmd, **kwargs):
        calls.append(cmd)
        return SimpleNamespace(returncode=0, stdout="/walls/beach\n")

    monkeypatch.setattr(svc, "run", fake_run)
    assert svc.default_images_dir() == "/walls/beach"
    assert calls[0][1:] == ["ui-wallpaper", "--source"]


def test_default_images_empty_when_wallpaper_module_unavailable(svc, monkeypatch):
    monkeypatch.setattr(svc, "run", lambda *a, **k: SimpleNamespace(returncode=1, stdout=""))
    assert svc.default_images_dir() == ""


def test_idle_seconds_reads_from_xidle_reader(svc, monkeypatch):
    class FakeReader:
        def stale(self):
            return False

        def ms(self):
            return 1500

    monkeypatch.setattr(svc, "_idle_reader", lambda: FakeReader())
    assert svc.idle_seconds() == 1.5
    assert svc.idle_available() is True


def test_idle_seconds_none_when_xidle_unavailable(svc, monkeypatch):
    monkeypatch.setattr(svc, "_idle_reader", lambda: None)
    assert svc.idle_seconds() is None
    assert svc.idle_available() is False


def test_sleep_handler_locks_only_when_sleeping_and_locker_set(svc):
    calls = []
    saver = SimpleNamespace(request_lock=lambda: calls.append(1), locker="i3lock -n")
    handler = svc.sleep_handler(saver)
    handler(False)
    assert calls == []
    handler(True)
    assert calls == [1]

    calls.clear()
    no_locker = SimpleNamespace(request_lock=lambda: calls.append(1), locker="")
    svc.sleep_handler(no_locker)(True)
    assert calls == []


def test_idle_seconds_reopens_when_x_socket_changes(svc, monkeypatch):
    first = SimpleNamespace(stale=lambda: True, ms=lambda: 111)
    second = SimpleNamespace(stale=lambda: False, ms=lambda: 222)
    calls = []

    def fake_reader():
        calls.append(1)
        return first if len(calls) == 1 else second

    monkeypatch.setattr(svc, "_idle_reader", fake_reader)
    assert svc.idle_seconds() == 0.222
    assert len(calls) == 2


def test_check_only_notes_empty_locker_when_auto_lock_on(svc, monkeypatch):
    lines = _check(svc, monkeypatch, feh=True, idle=True, cfg={"locker_command": ""})
    assert not any("无认证遮罩" in msg for _s, msg in lines), lines


def test_tick_polls_locker_even_when_idle_unavailable(svc, monkeypatch):
    saver = _saver(svc, monkeypatch)
    saver.idle_capable = False
    monkeypatch.setattr(svc, "idle_seconds", lambda: None)
    monkeypatch.setattr(svc.subprocess, "Popen", lambda *a, **k: SimpleNamespace(poll=lambda: 0))
    saver.locker = "true"
    saver.request_lock()
    assert saver.locked is True
    saver.tick()
    assert saver.locked is False
    assert saver.lock_blocked is True


def test_log_trims_to_keep_tail(svc, monkeypatch, tmp_path):
    monkeypatch.setattr(svc, "LOG", tmp_path / "screensaver.log")
    monkeypatch.setattr(svc, "LOG_MAX", 80)
    monkeypatch.setattr(svc, "LOG_KEEP", 40)
    for i in range(12):
        svc.log(f"event-{i}-padding")
    text = svc.LOG.read_text()
    assert len(text.encode()) <= 80, repr(text)
    assert "event-11-padding" in text, text


def test_count_images_and_shrink_path(svc, monkeypatch, tmp_path):
    (tmp_path / "sub").mkdir()
    (tmp_path / "a.jpg").write_text("x")
    (tmp_path / "sub" / "b.PNG").write_text("x")
    (tmp_path / "sub" / "c.webp").write_text("x")
    (tmp_path / "ignore.txt").write_text("x")
    assert svc.count_images(str(tmp_path)) == 3
    assert svc.count_images(str(tmp_path), limit=2) == 2
    assert svc.count_images(str(tmp_path / "missing")) == 0
    monkeypatch.setenv("HOME", str(tmp_path))
    assert svc.shrink_path(str(tmp_path / "a.jpg")) == "~/a.jpg"
    assert svc.shrink_path("/elsewhere/a.jpg") == "/elsewhere/a.jpg"


def test_resolve_locker_presets_direct_and_unknown(svc, monkeypatch, tmp_path):
    monkeypatch.setattr(svc, "LOG", tmp_path / "s.log")
    assert svc.resolve_locker("") == ""
    assert svc.resolve_locker("@none") == ""
    assert svc.resolve_locker("slock") == "slock"
    assert svc.resolve_locker("@i3lock") == "i3lock -n"
    assert svc.resolve_locker("@nope") == ""
    assert "未知的锁屏预设" in svc.LOG.read_text()


def test_conf_reads_keys_in_order_and_handles_missing(svc, monkeypatch):
    seen = []

    def fake_run(cmd, **kwargs):
        seen.append(cmd)
        return SimpleNamespace(returncode=0, stdout="1\n2\n")

    monkeypatch.setattr(svc, "run", fake_run)
    assert svc.conf("a", "b", "c") == {"a": "1", "b": "2", "c": ""}
    assert seen[0][1:] == ["config", "a", "b", "c"]

    monkeypatch.setattr(svc, "run", lambda *a, **k: None)
    assert svc.conf("a", "b") == {"a": "", "b": ""}


def test_dpms_enabled_reads_xset_output(svc, monkeypatch):
    monkeypatch.setattr(
        svc, "run", lambda *a, **k: SimpleNamespace(returncode=0, stdout="DPMS is Enabled\n")
    )
    assert svc.dpms_enabled() is True
    monkeypatch.setattr(
        svc, "run", lambda *a, **k: SimpleNamespace(returncode=0, stdout="DPMS is Disabled\n")
    )
    assert svc.dpms_enabled() is False


def test_feh_display_start_stop_and_alive(svc, monkeypatch):
    calls = []
    proc = SimpleNamespace(
        poll=lambda: None, terminate=lambda: calls.append("term"), wait=lambda **k: None
    )
    monkeypatch.setattr(svc.subprocess, "Popen", lambda cmd, **k: calls.append(cmd) or proc)
    d = svc.FehDisplay("/images", "5")
    assert d.start() is True
    assert d.alive() is True
    assert calls[0][0] == "feh" and calls[0][-2:] == ["5", "/images"]
    d.start()  # 已存活不重复起进程
    assert len([c for c in calls if isinstance(c, list)]) == 1
    d.stop()
    assert "term" in calls
    assert d.alive() is False


def test_saver_inhibit_dpms_and_shutdown(svc, monkeypatch):
    xset_calls = []
    monkeypatch.setattr(svc, "dpms_enabled", lambda: True)
    saver = _saver(svc, monkeypatch)
    monkeypatch.setattr(svc, "xset", lambda *a: xset_calls.append(a))
    assert saver.busy() is False
    cookie = saver.inhibit("app", "why")
    assert cookie == 1 and saver.busy() is True
    assert ("-dpms",) in xset_calls
    saver.uninhibit(cookie)
    assert saver.busy() is False
    assert ("+dpms",) in xset_calls
    saver.inhibit("app", "why")
    saver.shutdown()
    assert xset_calls.count(("+dpms",)) == 2
    assert saver.active_seconds() == 0


def _fake_dbus_env(monkeypatch, *, name_exists=False):
    class DBusException(Exception):
        pass

    class NameExistsException(DBusException):
        pass

    events = {"objects": [], "timeouts": [], "run": False, "bus_names": []}

    class FakeBus:
        def add_signal_receiver(self, *args, **kwargs):
            events["signal_receiver"] = (args, kwargs)

    class FakeObject:
        def __init__(self, bus, path):
            self.bus = bus
            self.path = path
            events["objects"].append(self)

    def method(*args, **kwargs):
        return lambda fn: fn

    class FakeName:
        def __init__(self, *args, **kwargs):
            if name_exists:
                raise NameExistsException()
            events["bus_names"].append(args[0])

    class FakeMainLoop:
        def run(self):
            events["run"] = True

        def quit(self):
            events["quit"] = True

    service = types.ModuleType("dbus.service")
    service.Object = FakeObject
    service.method = method
    service.BusName = FakeName

    dbus = types.ModuleType("dbus")
    dbus.__path__ = []
    dbus.service = service
    dbus.SessionBus = FakeBus
    dbus.SystemBus = FakeBus
    dbus.Boolean = bool
    dbus.UInt32 = int
    dbus.exceptions = SimpleNamespace(
        DBusException=DBusException, NameExistsException=NameExistsException
    )

    mainloop = types.ModuleType("dbus.mainloop")
    mainloop.__path__ = []
    glib_main = types.ModuleType("dbus.mainloop.glib")
    glib_main.DBusGMainLoop = lambda **kwargs: None
    mainloop.glib = glib_main
    dbus.mainloop = mainloop

    gi = types.ModuleType("gi")
    gi.__path__ = []
    repository = types.ModuleType("gi.repository")

    class GLib:
        PRIORITY_DEFAULT = 0

        @staticmethod
        def timeout_add(ms, fn):
            events["timeouts"].append((ms, fn))

        @staticmethod
        def unix_signal_add(prio, sig, cb):
            events.setdefault("signals", []).append((sig, cb))

        MainLoop = FakeMainLoop

    repository.GLib = GLib
    gi.repository = repository

    for name, mod in {
        "dbus": dbus,
        "dbus.service": service,
        "dbus.mainloop": mainloop,
        "dbus.mainloop.glib": glib_main,
        "gi": gi,
        "gi.repository": repository,
    }.items():
        monkeypatch.setitem(sys.modules, name, mod)
    return events


def test_main_gates_on_provider_and_wraps_dbus_service(svc, monkeypatch, tmp_path):
    monkeypatch.setattr(svc, "LOG", tmp_path / "service.log")
    monkeypatch.setattr(svc, "idle_available", lambda: False)
    monkeypatch.setattr(svc, "idle_seconds", lambda: None)
    xset_calls = []
    monkeypatch.setattr(svc, "xset", lambda *a: xset_calls.append(a))
    monkeypatch.setattr(svc, "close_idle", lambda: None)
    events = _fake_dbus_env(monkeypatch)

    def run_with_gate(gate_rc):
        def fake_run(cmd, **kwargs):
            if "power" in cmd:
                if gate_rc is None:
                    return None
                return SimpleNamespace(returncode=gate_rc, stdout="")
            if "config" in cmd:
                return SimpleNamespace(
                    returncode=0,
                    stdout="\n".join(["300", "10", "0", str(tmp_path / "images"), ""]),
                )
            return SimpleNamespace(returncode=0, stdout="")

        monkeypatch.setattr(svc, "run", fake_run)

    run_with_gate(1)
    assert svc.main() == 0
    assert "系统已有屏保" in svc.LOG.read_text()

    run_with_gate(None)
    assert svc.main() == 0
    assert "无法判断是否已有屏保" in svc.LOG.read_text()

    run_with_gate(0)
    assert svc.main() == 0
    assert [obj.path for obj in events["objects"]] == list(svc.PATHS)
    assert events["run"] is True and events["timeouts"][0][0] == int(svc.TICK * 1000)
    assert events["bus_names"] == [svc.IFACE]
    assert "服务启动" in svc.LOG.read_text() and "服务退出" in svc.LOG.read_text()

    # 适配层方法都转给 Saver
    obj = events["objects"][0]
    obj.SetActive(True)
    assert obj.GetActive() is True
    assert isinstance(obj.GetActiveTime(), int)
    cookie = obj.Inhibit("app", "why")
    obj.UnInhibit(cookie)
    obj.Activate()
    obj.Deactivate()
    obj.SimulateUserActivity()


def test_main_name_taken_and_missing_deps(svc, monkeypatch, tmp_path):
    monkeypatch.setattr(svc, "LOG", tmp_path / "service.log")
    monkeypatch.setattr(svc, "idle_available", lambda: False)
    monkeypatch.setattr(svc, "close_idle", lambda: None)
    monkeypatch.setattr(svc, "xset", lambda *a: None)
    monkeypatch.setattr(
        svc,
        "run",
        lambda cmd, **k: (
            SimpleNamespace(returncode=0, stdout="")
            if "power" in cmd
            else SimpleNamespace(returncode=0, stdout="300\n10\n0\n/tmp\n")
        ),
    )
    events = _fake_dbus_env(monkeypatch, name_exists=True)
    assert svc.main() == 0
    assert events["objects"] == []
    assert "总线上已经有屏保服务" in svc.LOG.read_text()

    monkeypatch.setitem(sys.modules, "dbus", None)
    assert svc.main() == 1
    assert "缺少依赖" in svc.LOG.read_text()
