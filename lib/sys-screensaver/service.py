#!/usr/bin/env python3
# sys-screensaver/service.py - 屏保服务：实现 org.freedesktop.ScreenSaver。
# 系统里已经有屏保（xscreensaver 在跑，或名单里的 D-Bus 名字被占）就自己退出，unit 保持 inactive。
# 画面只有两种：装了 feh + xprintidle 就轮播，否则用 X 自带的黑屏。锁屏命令来自 locker_command。

import os
import shutil
import signal
import subprocess
import sys
import threading
import time
from pathlib import Path

IFACE = "org.freedesktop.ScreenSaver"
# 历史路径与规范路径都注册：Chromium 用前者，老程序仍用后者
PATHS = ("/org/freedesktop/ScreenSaver", "/ScreenSaver")
LOG = Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local/state") / "omakase/logs/screensaver.log"
HERE = Path(__file__).resolve().parent
TICK = 2.0
CONFIG_KEYS = (
    "screensaver_idle_seconds",
    "screensaver_slide_seconds",
    "lock_idle_seconds",
    "screensaver_dir",
    "wallpaper_dir",
    "locker_command",
)
LOCKER_PRESETS = {
    "i3lock": "i3lock -n",
    "slock": "slock",
    "xsecurelock": "xsecurelock",
    "betterlockscreen": "betterlockscreen -l",
}
FEH = ("feh", "--fullscreen", "--auto-zoom", "--randomize", "--recursive", "--hide-pointer", "--slideshow-delay")
OMAKASE = HERE.parent.parent / "bin" / "omakase"
LOG_MAX = 256 * 1024
LOG_KEEP = 128 * 1024


def log(msg):
    try:
        LOG.parent.mkdir(parents=True, exist_ok=True)
        with LOG.open("a", encoding="utf-8") as f:
            f.write(f"{time.strftime('%F %T')} {msg}\n")
        if LOG.stat().st_size > LOG_MAX:
            data = LOG.read_bytes()[-LOG_KEEP:]
            LOG.write_bytes(data[data.find(b"\n") + 1 :])
    except OSError:
        pass


def run(cmd, **kwargs):
    """跑一条外部命令；起不来或超时都返回 None，让调用方自己决定降级。"""
    try:
        return subprocess.run(cmd, **kwargs)
    except (OSError, subprocess.SubprocessError):
        return None


def to_int(value, default):
    try:
        return int(value)
    except (TypeError, ValueError):
        return default


def conf(*keys):
    """一次 fork 读多个配置键（omakase config 一行一个、与参数同序）。"""
    out = run([str(OMAKASE), "config", *keys], capture_output=True, text=True, timeout=10)
    lines = out.stdout.splitlines() if out else []
    return {k: (lines[i] if i < len(lines) else "") for i, k in enumerate(keys)}


def idle_seconds():
    out = run(["xprintidle"], capture_output=True, text=True, timeout=2)
    ms = to_int(out.stdout.strip() if out else "", None)
    return None if ms is None else ms / 1000


def xset(*args):
    run(["xset", *args], timeout=2, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def dpms_enabled():
    """X 现在 DPMS 是开是关：恢复时按原样来，不改用户的电源策略。"""
    out = run(["xset", "q"], capture_output=True, text=True, timeout=2)
    return "DPMS is Enabled" in (out.stdout if out else "")


def resolve_locker(value):
    """locker_command：@预设 / 直接命令 / 空 = 不锁屏。"""
    if not value:
        return ""
    if not value.startswith("@"):
        return value
    cmd = LOCKER_PRESETS.get(value[1:])
    if not cmd:
        log(f"未知的锁屏预设：{value}（可选：{' '.join(LOCKER_PRESETS)}）")
    return cmd or ""


def pick_mode():
    if shutil.which("feh") and shutil.which("xprintidle"):
        return "feh"
    log("缺 feh / xprintidle，屏保只黑屏")
    return "blank"


class Saver:
    """屏保的状态机：画面、抑制、DPMS、自动锁屏。对外只有下面这几个动作。"""

    def __init__(self, cfg):
        self.mode = pick_mode()
        self.timeout = max(0, to_int(cfg.get("screensaver_idle_seconds"), 300))
        self.slide = str(to_int(cfg.get("screensaver_slide_seconds"), 10))
        self.lock_idle = to_int(cfg.get("lock_idle_seconds"), 0)
        self.locker = resolve_locker(cfg.get("locker_command") or "")
        self.images = (
            cfg.get("screensaver_dir")
            or cfg.get("wallpaper_dir")
            or str(HERE.parent.parent / "vendor/dynamic-wallpaper/images")
        )
        self.mutex = threading.Lock()
        self.feh = None  # 屏保自己起的 feh
        self.active = False
        self.forced_at = None  # 手动 Activate / 无认证遮屏：非 None 表示要等输入才收
        self.locked = False
        self.lock_blocked = False  # 刚锁过，等用户动一下再重新武装
        self.since = 0
        self.inhibitors = {}
        self.cookie = 0
        self.dpms_saved = None  # 非 None = 抑制期间我们把 DPMS 关了，值是用户原本的开关

    def activate(self, forced=False):
        with self.mutex:
            if forced:
                self.forced_at = time.time()
            if self.active or not self._show():
                return
            self.active = True
            self._mark()
            log(f"屏保开始（{self.mode}）")

    def deactivate(self):
        with self.mutex:
            self._hide()
            if self.active:
                log("屏保收起")
            self.active = False
            self.forced_at = None
            self._mark()

    def request_lock(self):
        threading.Thread(target=self._lock_thread, daemon=True).start()

    def inhibit(self, app, reason):
        with self.mutex:
            self.cookie += 1
            self.inhibitors[self.cookie] = (app or "", reason or "")
            self._mark()
            log(f"抑制：{app or '?'}（{reason or '?'}）")
            self.sync_dpms()
            return self.cookie

    def uninhibit(self, cookie):
        with self.mutex:
            if self.inhibitors.pop(int(cookie), None) is None:
                return
            self._mark()
            log(f"解除抑制：{cookie}")
            self.sync_dpms()

    def busy(self):
        return self.active or bool(self.inhibitors)

    def active_seconds(self):
        return int(time.time() - self.since) if self.since else 0

    def _show(self):
        if self.mode == "blank":
            xset("s", "on")
            xset("s", "activate")
            return True
        if self.feh and self.feh.poll() is None:
            return True
        if not os.path.isdir(self.images):
            log(f"图源目录不存在：{self.images}")
            return False
        try:
            self.feh = subprocess.Popen(
                [*FEH, self.slide, self.images],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
        except (OSError, subprocess.SubprocessError) as e:
            log(f"feh 启动失败：{e}")
            return False
        return True

    def _hide(self):
        if self.mode == "blank":
            xset("s", "reset")
            xset("s", "off")
            return
        if not self.feh:
            return
        if self.feh.poll() is None:
            self.feh.terminate()
            try:
                self.feh.wait(timeout=3)
            except subprocess.TimeoutExpired:
                self.feh.kill()
        self.feh = None

    def sync_dpms(self):
        want = bool(self.inhibitors)
        holding = self.dpms_saved is not None
        if want and not holding:
            self.dpms_saved = dpms_enabled()
            if self.dpms_saved:
                xset("-dpms")
        elif not want and holding:
            if self.dpms_saved:
                xset("+dpms")
            self.dpms_saved = None

    def run(self):
        while True:
            try:
                self.tick()
            except Exception as e:  # 一次异常不能让循环死掉
                log(f"空闲循环异常：{e}")
            time.sleep(TICK)

    def tick(self):
        idle = idle_seconds()
        self.sync_dpms()
        if idle is None:
            return
        if idle < 1:
            self.lock_blocked = False  # 用户回来了，重新武装自动锁
        if self.locked:
            return
        if self.inhibitors:
            self.deactivate()
            return
        if self.lock_idle and idle >= self.lock_idle and not self.lock_blocked:
            self.locked = True  # 先占住，避免下个窗口重复触发
            self.request_lock()
            return
        if self.timeout and idle >= self.timeout:
            self.activate()
            return
        if not self.active:
            return
        # 手动遮屏宽限 1 秒后，任何输入就收；自动显示的屏保按空闲阈值收
        if self.forced_at is None or (idle < 0.3 and time.time() - self.forced_at > 1):
            self.deactivate()

    def _lock_thread(self):
        self.deactivate()  # 先收画面，锁屏器自己会画
        auth = self._do_lock()
        with self.mutex:
            self.locked = False
            self.lock_blocked = True
            if auth:  # 认证锁解锁后恢复正常空闲判定；无认证遮屏继续等输入
                self.forced_at = None
        log("解锁" if auth else "遮屏中（无认证），等输入")

    def _do_lock(self):
        """返回 True 表示锁屏器接手了画面。"""
        done = run(["bash", "-c", self.locker]) if self.locker else None
        if done and done.returncode == 0:
            return True
        log("锁屏器没接手（未配置或失败），只跑屏保（无认证）")
        self.activate(forced=True)
        return False

    def _mark(self):
        if (self.active or self.inhibitors) and not self.since:
            self.since = time.time()
        elif not self.active and not self.inhibitors:
            self.since = 0

    def shutdown(self):
        self.deactivate()
        if self.dpms_saved:
            xset("+dpms")


def main():
    try:
        import dbus
        import dbus.mainloop.glib
        import dbus.service
        from gi.repository import GLib
    except ImportError as e:
        log(f"缺少依赖（{e}）：需要 python3-dbus 与 python3-gi")
        print(f"sys-screensaver: 缺少依赖（{e}）", file=sys.stderr)
        return 1

    # 「轮到我们了吗」只有一份判据：power screensaver --needed
    gate = run([str(OMAKASE), "power", "screensaver", "--needed"])
    if gate is None:
        log(f"找不到 {OMAKASE}，无法判断是否已有屏保，本服务退出")
        return 0
    if gate.returncode != 0:
        log("系统已有屏保（xscreensaver 或 D-Bus 服务），本服务退出")
        return 0

    dbus.mainloop.glib.DBusGMainLoop(set_as_default=True)
    bus = dbus.SessionBus()
    saver = Saver(conf(*CONFIG_KEYS))

    class ScreenSaver(dbus.service.Object):
        """适配层：规范方法全部转给 Saver，自己不留状态。"""

        @dbus.service.method(IFACE, in_signature="", out_signature="")
        def Activate(self):
            saver.activate(forced=True)

        @dbus.service.method(IFACE, in_signature="", out_signature="")
        def Deactivate(self):
            saver.deactivate()

        @dbus.service.method(IFACE, in_signature="", out_signature="")
        def Lock(self):
            saver.request_lock()

        @dbus.service.method(IFACE, in_signature="", out_signature="")
        def SetActive(self, on):
            saver.activate(forced=True) if on else saver.deactivate()

        @dbus.service.method(IFACE, in_signature="", out_signature="b")
        def GetActive(self):
            return dbus.Boolean(saver.busy())

        @dbus.service.method(IFACE, in_signature="", out_signature="u")
        def GetActiveTime(self):
            return dbus.UInt32(saver.active_seconds())

        @dbus.service.method(IFACE, in_signature="ss", out_signature="u")
        def Inhibit(self, app, reason):
            return dbus.UInt32(saver.inhibit(app, reason))

        @dbus.service.method(IFACE, in_signature="u", out_signature="")
        def UnInhibit(self, cookie):
            saver.uninhibit(cookie)

        @dbus.service.method(IFACE, in_signature="", out_signature="")
        def SimulateUserActivity(self):
            xset("s", "reset")
            saver.deactivate()

    try:
        name = dbus.service.BusName(IFACE, bus=bus, do_not_queue=True)
    except dbus.exceptions.NameExistsException:
        log("总线上已经有屏保服务，本服务退出")
        return 0
    for path in PATHS:
        ScreenSaver(bus, path)

    threading.Thread(target=saver.run, daemon=True).start()
    log(f"服务启动（{saver.mode}，空闲阈值 {saver.timeout}s）")

    loop = GLib.MainLoop()
    # 用 GLib 的信号源收 SIGTERM/SIGINT：Python 的 signal 在 GLib 主循环里不一定及时
    for sig in (signal.SIGTERM, signal.SIGINT):
        GLib.unix_signal_add(GLib.PRIORITY_DEFAULT, sig, loop.quit)
    try:
        loop.run()
    finally:
        saver.shutdown()
    log("服务退出")
    del name
    return 0


if __name__ == "__main__":
    if {"-h", "--help"} & set(sys.argv[1:]):
        print("omakase sys-screensaver - 屏保服务：实现 org.freedesktop.ScreenSaver（unit 用，前台运行）")
        sys.exit(0)
    sys.exit(main())
