"""屏保服务的空闲 tick 护栏：睡觉时零外部命令、零 fork。"""

from __future__ import annotations

import importlib.util
from pathlib import Path
from typing import Any, cast

from support.omakase import REPO_ROOT


def _load_service() -> Any:
    path = REPO_ROOT / "lib" / "sys-screensaver" / "service.py"
    spec = importlib.util.spec_from_file_location("omakase_screensaver_idle", path)
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    cast(Any, spec.loader).exec_module(module)
    return module


def test_idle_tick_spawns_no_commands(tmp_path: Path, monkeypatch: Any):
    """空闲阈值内每次 TICK 只读空闲秒数：不查全屏、不碰 xset / subprocess。"""
    svc = _load_service()
    monkeypatch.setattr(svc, "LOG", tmp_path / "screensaver.log")
    monkeypatch.setattr(svc, "idle_available", lambda: True)
    monkeypatch.setattr(svc.shutil, "which", lambda name: None)  # 用 BlankDisplay，不碰 feh
    monkeypatch.setattr(svc, "default_images_dir", lambda: str(tmp_path))
    saver = svc.Saver({"screensaver_idle_seconds": "300"})
    monkeypatch.setattr(svc, "idle_seconds", lambda: 10.0)

    def boom(*args: Any, **kwargs: Any) -> None:
        raise AssertionError(f"空闲 tick 不该执行外部命令：{args!r}")

    monkeypatch.setattr(svc.subprocess, "run", boom)
    monkeypatch.setattr(svc.subprocess, "Popen", boom)
    for _ in range(60):
        saver.tick()
    assert saver.active is False


def _saver(svc: Any, **cfg: str) -> Any:
    return svc.Saver(cfg or {"screensaver_idle_seconds": "300"})


def test_error_paths_swallow_failures(tmp_path: Path, monkeypatch: Any):
    svc = _load_service()
    blocker = tmp_path / "blocker"
    blocker.write_text("file")
    monkeypatch.setattr(svc, "LOG", blocker / "x.log")
    # 父目录建不出来时 log 只能吞掉错误，不能把服务打崩
    svc.log("boom")

    monkeypatch.setattr(svc.subprocess, "run", lambda *a, **k: (_ for _ in ()).throw(OSError("no")))
    assert svc.run(["x"]) is None

    monkeypatch.setenv("DISPLAY", "dumb")
    assert svc._display_socket_key() is None
    monkeypatch.setenv("DISPLAY", ":0")
    monkeypatch.setattr(svc.os, "stat", lambda path: (_ for _ in ()).throw(FileNotFoundError(path)))
    assert svc._display_socket_key() is None


def test_idle_reader_caches_failure_and_close_resets(monkeypatch: Any):
    svc = _load_service()
    monkeypatch.setattr(svc, "XIdle", lambda: (_ for _ in ()).throw(OSError("no x")))
    monkeypatch.setattr(svc, "_IDLE_TRIED", False)
    monkeypatch.setattr(svc, "_IDLE", None)
    assert svc.idle_available() is False
    assert svc._IDLE_TRIED is True

    closed: list[bool] = []

    class FakeIdle:
        def close(self) -> None:
            closed.append(True)

    monkeypatch.setattr(svc, "_IDLE", FakeIdle())
    svc.close_idle()
    assert closed == [True]
    assert svc._IDLE is None and svc._IDLE_TRIED is False


def test_x_io_error_exits_2_and_log_swallowed(monkeypatch: Any):
    svc = _load_service()
    monkeypatch.setattr(svc, "log", lambda msg: (_ for _ in ()).throw(OSError("no")))
    calls: list[int] = []
    monkeypatch.setattr(svc.os, "_exit", lambda code: calls.append(code))
    svc._on_x_io_error(None)
    assert calls == [2]


def test_feh_stop_kills_on_timeout_and_idle_tick_reset(monkeypatch: Any):
    svc = _load_service()
    monkeypatch.setattr(svc, "idle_available", lambda: True)
    monkeypatch.setattr(svc.shutil, "which", lambda name: None)
    monkeypatch.setattr(svc, "idle_seconds", lambda: 0.0)
    saver = _saver(svc)
    saver.lock_blocked = True
    saver.tick()
    assert saver.lock_blocked is False

    kills: list[bool] = []

    class Proc:
        def poll(self) -> None:
            return None

        def terminate(self) -> None:
            return None

        def wait(self, timeout: int = 0) -> None:
            raise svc.subprocess.TimeoutExpired("feh", timeout)

        def kill(self) -> None:
            kills.append(True)

    display = svc.FehDisplay("images", "5")
    display.proc = Proc()
    display.stop()
    assert kills == [True]


def test_tick_inhibited_deactivates_and_lock_idle_requests_lock(tmp_path: Path, monkeypatch: Any):
    svc = _load_service()
    monkeypatch.setattr(svc, "LOG", tmp_path / "screensaver.log")
    monkeypatch.setattr(svc, "idle_available", lambda: True)
    monkeypatch.setattr(svc.shutil, "which", lambda name: None)
    monkeypatch.setattr(svc, "default_images_dir", lambda: str(tmp_path))
    monkeypatch.setattr(svc, "xset", lambda *a: None)
    # sync_dpms 的 dpms_enabled 走 svc.run(["xset", "q"])：先禁掉真实查询
    monkeypatch.setattr(svc, "run", lambda *a, **k: None)

    saver = _saver(svc)
    saver.inhibitors[1] = ("app", "reason")
    deactivated: list[bool] = []
    saver.deactivate = lambda: deactivated.append(True)
    monkeypatch.setattr(svc, "idle_seconds", lambda: 10.0)
    saver.tick()
    assert deactivated == [True]

    monkeypatch.setattr(svc, "idle_seconds", lambda: 120.0)
    saver.lock_idle = 60
    locked: list[bool] = []
    saver.request_lock = lambda: locked.append(True)
    saver.inhibitors.clear()
    saver.tick()
    assert locked == [True]
    del saver.request_lock

    saver.uninhibit(999)
    monkeypatch.setattr(
        svc.subprocess, "Popen", lambda *a, **k: (_ for _ in ()).throw(OSError("no bash"))
    )
    monkeypatch.setattr(svc, "xset", lambda *a: None)
    saver.locker = "slock"
    saver.locked = False
    saver.request_lock()
    assert saver.locked is False


def test_poll_locker_edges_and_check_missing_images(tmp_path: Path, monkeypatch: Any):
    svc = _load_service()
    monkeypatch.setattr(svc, "LOG", tmp_path / "screensaver.log")
    # 别真的找 feh / 调 xset：_lock_fallthrough 会 activate，测试里只许用安全空白显示
    monkeypatch.setattr(svc, "idle_available", lambda: True)
    monkeypatch.setattr(svc.shutil, "which", lambda name: None)
    monkeypatch.setattr(svc, "xset", lambda *a: None)
    monkeypatch.setattr(svc, "run", lambda *a, **k: None)
    monkeypatch.setattr(svc, "default_images_dir", lambda: str(tmp_path))
    saver = _saver(svc)
    saver._poll_locker()  # 没有锁屏进程

    class Proc:
        def __init__(self, rc: Any) -> None:
            self.rc = rc

        def poll(self) -> Any:
            return self.rc

    saver.locked = True
    saver.locker_proc = Proc(None)
    saver._poll_locker()
    assert saver.locked is True
    saver.locker_proc = Proc(1)
    saver._poll_locker()
    assert saver.locked is False and saver.lock_blocked is True

    monkeypatch.setattr(svc, "idle_available", lambda: True)
    monkeypatch.setattr(svc.shutil, "which", lambda name: f"/usr/bin/{name}")
    monkeypatch.setattr(
        svc,
        "conf",
        lambda *keys: {k: "" for k in keys},
    )
    monkeypatch.setattr(svc, "default_images_dir", lambda: "")
    lines = [line.split("\t", 1) for line in svc.check()]
    assert any(status == "bad" and "没有可用的屏保图源" in msg for status, msg in lines), lines
