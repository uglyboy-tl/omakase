#!/usr/bin/env python3
# sys/screensaver.py - 屏保兜底服务：实现 org.freedesktop.ScreenSaver（与管理层的其他提供方平级）。
# 系统里已有屏保（xscreensaver 或名单里的 D-Bus 名被占）就自己退出；画面优先 feh 轮播，否则黑屏。

import ctypes
import os
import re
import shutil
import signal
import subprocess
import sys
import time
from pathlib import Path

IFACE = "org.freedesktop.ScreenSaver"
# 历史路径与规范路径都注册：Chromium 用前者，老程序仍用后者
PATHS = ("/org/freedesktop/ScreenSaver", "/ScreenSaver")
LOG = (
    Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local/state")
    / "omakase/logs/screensaver.log"
)
HERE = Path(__file__).resolve().parent
TICK = 1.0
CONFIG_KEYS = (
    "screensaver_idle_seconds",
    "screensaver_slide_seconds",
    "lock_idle_seconds",
    "screensaver_dir",
    "locker_backend",
)
LOCKER_PRESETS = {
    "i3lock": "i3lock -n",
    "slock": "slock",
    "xsecurelock": "xsecurelock",
    "betterlockscreen": "betterlockscreen -l",
}
FEH = (
    "feh",
    "--fullscreen",
    "--auto-zoom",
    "--randomize",
    "--recursive",
    "--hide-pointer",
    "--slideshow-delay",
)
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


# Xlib 的致命 IO 错误默认 exit(1)；unit 把 1 当「缺依赖、不重启」，这里改成 exit(2) 让 systemd 重启
_XIO_CB = ctypes.CFUNCTYPE(ctypes.c_int, ctypes.c_void_p)
_XIO_HANDLER = None


def _on_x_io_error(_display):
    try:
        log("X 连接断开，退出，等 systemd 重启")
    except Exception:
        pass
    os._exit(2)


def _display_socket_key():
    display = os.environ.get("DISPLAY", "")
    if ":" not in display:
        return None
    num = display.split(":", 1)[1].split(".", 1)[0]
    try:
        st = os.stat(f"/tmp/.X11-unix/X{num}")
    except OSError:
        return None
    return (st.st_dev, st.st_ino)


class _XScreenSaverInfo(ctypes.Structure):
    _fields_ = (
        ("window", ctypes.c_ulong),
        ("state", ctypes.c_int),
        ("kind", ctypes.c_int),
        ("til_or_since", ctypes.c_ulong),
        ("idle", ctypes.c_ulong),
        ("eventMask", ctypes.c_ulong),
    )


class XIdle:
    """进程内查 X 空闲（libXss 的 XScreenSaverQueryInfo），不需要外部命令。"""

    def __init__(self):
        global _XIO_HANDLER
        x11 = ctypes.CDLL("libX11.so.6")
        xss = ctypes.CDLL("libXss.so.1")
        if _XIO_HANDLER is None:
            _XIO_HANDLER = _XIO_CB(_on_x_io_error)
            x11.XSetIOErrorHandler.argtypes = [ctypes.c_void_p]
            x11.XSetIOErrorHandler.restype = ctypes.c_void_p
            x11.XSetIOErrorHandler(ctypes.cast(_XIO_HANDLER, ctypes.c_void_p))
        x11.XOpenDisplay.argtypes = [ctypes.c_char_p]
        x11.XOpenDisplay.restype = ctypes.c_void_p
        x11.XDefaultRootWindow.argtypes = [ctypes.c_void_p]
        x11.XDefaultRootWindow.restype = ctypes.c_ulong
        x11.XCloseDisplay.argtypes = [ctypes.c_void_p]
        x11.XCloseDisplay.restype = ctypes.c_int
        xss.XScreenSaverQueryExtension.argtypes = [
            ctypes.c_void_p,
            ctypes.POINTER(ctypes.c_int),
            ctypes.POINTER(ctypes.c_int),
        ]
        xss.XScreenSaverQueryExtension.restype = ctypes.c_int
        xss.XScreenSaverQueryInfo.argtypes = [
            ctypes.c_void_p,
            ctypes.c_ulong,
            ctypes.POINTER(_XScreenSaverInfo),
        ]
        xss.XScreenSaverQueryInfo.restype = ctypes.c_int

        display = x11.XOpenDisplay(None)
        if not display:
            raise OSError("无法打开 X display（DISPLAY 未设置或不可用）")
        self._x11 = x11
        self._xss = xss
        self._display = display
        event, error = ctypes.c_int(), ctypes.c_int()
        if not xss.XScreenSaverQueryExtension(display, ctypes.byref(event), ctypes.byref(error)):
            x11.XCloseDisplay(display)
            self._display = None
            raise OSError("X server 没有 XScreenSaver 扩展")
        self._root = x11.XDefaultRootWindow(display)
        self._info = _XScreenSaverInfo()
        self._sock = _display_socket_key()

    def stale(self):
        """X server 重建后 socket inode 会变，旧 Display 不能再用。"""
        return self._sock is not None and _display_socket_key() != self._sock

    def ms(self):
        ok = self._xss.XScreenSaverQueryInfo(self._display, self._root, ctypes.byref(self._info))
        return int(self._info.idle) if ok else None

    def close(self):
        if self._display:
            self._x11.XCloseDisplay(self._display)
            self._display = None


_IDLE = None
_IDLE_TRIED = False


def _idle_reader():
    global _IDLE, _IDLE_TRIED
    if not _IDLE_TRIED:
        _IDLE_TRIED = True
        try:
            _IDLE = XIdle()
        except (OSError, AttributeError):
            _IDLE = None
    return _IDLE


def idle_available():
    return _idle_reader() is not None


def idle_seconds():
    global _IDLE, _IDLE_TRIED
    reader = _idle_reader()
    if reader is not None and reader.stale():
        # 旧连接可能已断：不调 XCloseDisplay（flush 会触发 Xlib IO 错误），直接丢掉重开
        _IDLE = None
        _IDLE_TRIED = False
        reader = _idle_reader()
    if reader is None:
        return None
    ms = reader.ms()
    return None if ms is None else ms / 1000


def close_idle():
    global _IDLE, _IDLE_TRIED
    if _IDLE is not None:
        _IDLE.close()
    _IDLE = None
    _IDLE_TRIED = False


def active_window_fullscreen():
    """活动窗口全屏时不进自动屏保：mpv 用 XScreenSaverSuspend，不走 D-Bus 抑制。"""
    out = run(["xprop", "-root", "_NET_ACTIVE_WINDOW"], capture_output=True, text=True, timeout=0.5)
    if not out or out.returncode != 0:
        return False
    ids = re.findall(r"0x[0-9a-fA-F]+", out.stdout)
    if not ids or int(ids[-1], 16) == 0:
        return False
    out = run(
        ["xprop", "-id", ids[-1], "_NET_WM_STATE"], capture_output=True, text=True, timeout=0.5
    )
    return bool(out and out.returncode == 0 and "_NET_WM_STATE_FULLSCREEN" in out.stdout)


def xset(*args):
    run(["xset", *args], timeout=2, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def dpms_enabled():
    """X 现在 DPMS 是开是关：恢复时按原样来，不改用户的电源策略。"""
    out = run(["xset", "q"], capture_output=True, text=True, timeout=2)
    return "DPMS is Enabled" in (out.stdout if out else "")


def shrink_path(path):
    home = str(Path.home())
    return "~" + path[len(home) :] if path.startswith(home) else path


def count_images(directory, limit=200):
    n = 0
    for _root, _dirs, files in os.walk(directory):
        for name in files:
            if name.lower().endswith((".jpg", ".jpeg", ".png", ".webp")):
                n += 1
                if n >= limit:
                    return n
    return n


def sleep_handler(saver):
    """logind PrepareForSleep(true) → 先锁屏（合盖/电源键/直接 systemctl suspend 都覆盖）。"""

    def on_prepare_for_sleep(sleeping):
        if sleeping and saver.locker:
            log("系统即将睡眠，先锁屏")
            saver.request_lock()

    return on_prepare_for_sleep


def check():
    """兜底实现的体检（`--check`，doctor 调）：一行一个 `<状态>\t<消息>`。"""
    lines = []

    def emit(status, msg):
        lines.append(f"{status}\t{msg}")

    has_feh = bool(shutil.which("feh"))
    has_idle = idle_available()
    cfg = conf("screensaver_dir", "locker_backend", "lock_idle_seconds")
    if not has_idle:
        emit("bad", "缺 libXss 或打不开 X display：不做空闲判定，自动屏保不会触发")
    if has_feh and has_idle:
        images = cfg.get("screensaver_dir") or ""
        if not images:
            emit("note", "未配置 screensaver_dir：只用 X 自带黑屏（不轮播图片）")
        elif not os.path.isdir(images):
            emit("bad", f"图源目录不存在：{shrink_path(images)}")
        else:
            n = count_images(images)
            if n == 0:
                emit("bad", f"图源目录里没有图片：{shrink_path(images)}")
            else:
                emit("ok", "feh + libXss：轮播图片")
                emit("ok", f"图源 {shrink_path(images)}（至少 {n} 张）")
    elif has_idle:
        emit("note", "缺 feh：只用 X 自带的黑屏")

    locker = cfg.get("locker_backend") or "auto"
    ok, msg = backend_check(locker)
    if not ok:
        emit("bad", msg)
    elif to_int(cfg.get("lock_idle_seconds"), 0) > 0:
        if locker == "none":
            emit("note", "lock_idle_seconds 已开但 locker_backend=none：到点只会出无认证遮罩")
        else:
            ok, _resolved, _msg = backend_resolve(locker)
            if not ok:
                emit("note", "lock_idle_seconds 已开但无可用锁屏器：到点只会出无认证遮罩")
    return lines


def resolve_locker(value):
    """locker_backend：与协议 resolve 同一套解析，返回可执行的锁屏命令。"""
    value = value or "auto"
    ok, resolved, _msg = backend_resolve(value)
    if not ok:
        if value not in ("auto", "none") and value not in LOCKER_PRESETS:
            log(f"未知的锁屏后端：{value}（可选：auto none {' '.join(LOCKER_PRESETS)}）")
        return ""
    if resolved == "none":
        return ""
    if resolved == "custom":
        return os.environ.get("OMAKASE_LOCKER_CMD", "")
    return LOCKER_PRESETS.get(resolved, "")


class BlankDisplay:
    """X 自带黑屏：xset 打开屏幕保护并立即激活。"""

    name = "blank"

    def __init__(self, idle_capable):
        self.idle_capable = idle_capable

    def start(self):
        xset("s", "on")
        xset("s", "activate")
        return True

    def stop(self):
        xset("s", "reset")
        if self.idle_capable:
            xset("s", "off")

    def alive(self):
        return True


class FehDisplay:
    """feh 图片轮播；进程退出/启动失败由 Saver 回退到 BlankDisplay。"""

    name = "feh"

    def __init__(self, images, slide):
        self.images = images
        self.slide = slide
        self.proc = None

    def start(self):
        if self.alive():
            return True
        try:
            self.proc = subprocess.Popen(
                [*FEH, self.slide, self.images],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
        except (OSError, subprocess.SubprocessError) as e:
            log(f"feh 启动失败：{e}")
            return False
        return True

    def stop(self):
        proc = self.proc
        self.proc = None
        if proc is None or proc.poll() is not None:
            return
        proc.terminate()
        try:
            proc.wait(timeout=3)
        except subprocess.TimeoutExpired:
            proc.kill()

    def alive(self):
        return self.proc is not None and self.proc.poll() is None


class Saver:
    """屏保的状态机：画面、抑制、DPMS、自动锁屏。对外只有下面这几个动作。"""

    def __init__(self, cfg):
        self.idle_capable = idle_available()
        self.timeout = max(0, to_int(cfg.get("screensaver_idle_seconds"), 300))
        self.slide = str(to_int(cfg.get("screensaver_slide_seconds"), 10))
        self.lock_idle = to_int(cfg.get("lock_idle_seconds"), 0)
        self.locker = resolve_locker(cfg.get("locker_backend") or "")
        self.images = cfg.get("screensaver_dir") or ""
        self.display = self._make_display()
        self.locker_proc = None
        self.active = False
        self.forced_at = None  # 手动 Activate / 无认证遮屏：非 None 表示要等输入才收
        self.locked = False
        self.lock_blocked = False  # 刚锁过，等用户动一下再重新武装
        self.since = 0
        self.inhibitors = {}
        self.cookie = 0
        self.dpms_saved = None  # 非 None = 抑制期间我们把 DPMS 关了，值是用户原本的开关

    def _make_display(self):
        if not self.idle_capable:
            log("无法查询 X 空闲（缺 libXss 或 DISPLAY 不可用）：不做空闲判定")
            return BlankDisplay(False)
        if self.images and shutil.which("feh"):
            return FehDisplay(self.images, self.slide)
        if self.images:
            log("缺 feh：屏保只黑屏")
        else:
            log("未配置 screensaver_dir：屏保只黑屏")
        return BlankDisplay(True)

    def _fallback_blank(self, why):
        self.display.stop()
        self.display = BlankDisplay(self.idle_capable)
        log(f"{why}，改用 X 自带黑屏")
        self.display.start()

    def activate(self, forced=False):
        if forced:
            self.forced_at = time.time()
        if self.active:
            return
        if not self.display.start():
            self._fallback_blank("屏保进程起不来")
        self.active = True
        self._mark()
        log(f"屏保开始（{self.display.name}）")

    def deactivate(self):
        self.display.stop()
        if self.active:
            log("屏保收起")
        self.active = False
        self.forced_at = None
        self._mark()

    def request_lock(self):
        if self.locked:
            return
        self.locked = True
        self.deactivate()
        if self.locker:
            try:
                self.locker_proc = subprocess.Popen(["bash", "-c", self.locker])
            except (OSError, subprocess.SubprocessError) as e:
                log(f"锁屏器启动失败：{e}")
                self._lock_fallthrough(failed=True)
        else:
            self._lock_fallthrough()

    def inhibit(self, app, reason):
        self.cookie += 1
        self.inhibitors[self.cookie] = (app or "", reason or "")
        self._mark()
        log(f"抑制：{app or '?'}（{reason or '?'}）")
        self.sync_dpms()
        return self.cookie

    def uninhibit(self, cookie):
        if self.inhibitors.pop(int(cookie), None) is None:
            return
        self._mark()
        log(f"解除抑制：{cookie}")
        self.sync_dpms()

    def busy(self):
        return self.active or bool(self.inhibitors)

    def active_seconds(self):
        return int(time.time() - self.since) if self.since else 0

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

    def tick(self):
        idle = idle_seconds()
        self.sync_dpms()
        if self.locked:
            self._poll_locker()
            return
        if idle is None:
            return
        if idle < 1:
            self.lock_blocked = False  # 用户回来了，重新武装自动锁
        if self.inhibitors:
            self.deactivate()
            return
        if self.lock_idle and idle >= self.lock_idle and not self.lock_blocked:
            self.request_lock()
            return
        # 只在要进屏保的时刻查全屏：空闲时零额外开销；手动 Activate（forced_at）不受影响
        if self.timeout and idle >= self.timeout:
            if self.active:
                if not self.display.alive():
                    self._fallback_blank("屏保进程已退出")
                return
            if self.forced_at is None and active_window_fullscreen():
                return
            self.activate()
            return
        if not self.active:
            return
        # 手动遮屏宽限 1 秒后，任何输入就收；自动显示的屏保按空闲阈值收
        if self.forced_at is None or (idle < 0.3 and time.time() - self.forced_at > 1):
            self.deactivate()

    def _poll_locker(self):
        """轮询锁屏器进程：退出 0 = 认证解锁，非 0 = 没接手，退回无认证遮罩。"""
        proc = self.locker_proc
        if proc is None:
            return
        rc = proc.poll()
        if rc is None:
            return
        self.locker_proc = None
        self.locked = False
        self.lock_blocked = True
        if rc == 0:
            self.forced_at = None
            log("解锁")
        else:
            self._lock_fallthrough(failed=True)

    def _lock_fallthrough(self, failed=False):
        log("锁屏器没接手（未配置或失败），只跑屏保（无认证）")
        if failed:
            run(
                [str(OMAKASE), "notify", "-e", "锁屏器没接手，只显示无认证遮罩"],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=3,
            )
        self.locker_proc = None
        self.locked = False
        self.lock_blocked = True
        self.activate(forced=True)
        log("遮屏中（无认证），等输入")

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
    try:
        system_bus = dbus.SystemBus()
        system_bus.add_signal_receiver(
            sleep_handler(saver),
            signal_name="PrepareForSleep",
            dbus_interface="org.freedesktop.login1.Manager",
            path="/org/freedesktop/login1",
        )
    except dbus.exceptions.DBusException as e:
        log(f"连不上 system bus，不监听睡眠信号：{e}")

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

        @dbus.service.method(IFACE, in_signature="b", out_signature="")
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

    # X 自带屏保交给本服务接管（外部屏保在场时这个服务不会启动）；
    # 查不了 X 空闲就不接管计时，保持 X 自带屏保的用户设置，但 tick 仍要跑：锁屏器进程靠它轮询
    if saver.idle_capable:
        xset("s", "off")
    else:
        log("无法查询 X 空闲（缺 libXss 或 DISPLAY 不可用）：不做空闲判定，X 自带屏保保持用户设置")

    def on_tick():
        try:
            saver.tick()
        except Exception as e:  # 一次异常不能让循环死掉
            log(f"空闲循环异常：{e}")
        return True

    on_tick()
    GLib.timeout_add(int(TICK * 1000), on_tick)
    log(f"服务启动（{saver.display.name}，空闲阈值 {saver.timeout}s）")

    loop = GLib.MainLoop()
    # 用 GLib 的信号源收 SIGTERM/SIGINT：Python 的 signal 在 GLib 主循环里不一定及时
    for sig in (signal.SIGTERM, signal.SIGINT):
        GLib.unix_signal_add(GLib.PRIORITY_DEFAULT, sig, loop.quit)
    try:
        loop.run()
    finally:
        saver.shutdown()
        close_idle()
    log("服务退出")
    del name
    return 0


def _locker_cmd_available(name):
    cmd = LOCKER_PRESETS.get(name or "")
    return bool(cmd and shutil.which(cmd.split()[0]))


def _locker_auto():
    if os.environ.get("OMAKASE_LOCKER_CMD"):
        return "custom"
    for name in LOCKER_PRESETS:
        if _locker_cmd_available(name):
            return name
    return ""


def backend_choices():
    print("none")
    for name in LOCKER_PRESETS:
        if _locker_cmd_available(name):
            print(name)


def backend_check(value):
    if value in ("auto", "none") or value in LOCKER_PRESETS:
        return True, ""
    return (
        False,
        f"locker_backend 只能是 auto none {' '.join(LOCKER_PRESETS)}：{value or '空'}",
    )


def backend_resolve(value):
    ok, msg = backend_check(value)
    if not ok:
        return False, "", msg
    if value == "none":
        return True, "none", ""
    if value == "auto":
        found = _locker_auto()
        if found:
            return True, found, ""
        return False, "", f"locker_backend 无可用后端：{'/'.join(LOCKER_PRESETS)}"
    if _locker_cmd_available(value):
        return True, value, ""
    found = _locker_auto()
    if found:
        return True, found, ""
    return False, "", f"locker_backend {value} 不可用，且无可回退后端"


def backend_requires():
    return [
        "sys/screensaver\tbad\tlib:Xss\t空闲检测（libXss）",
        "sys/screensaver\tbad\tpy:dbus\t屏保 D-Bus 服务（python3-dbus）",
        "sys/screensaver\tbad\tpy:gi\tGLib 主循环（python3-gi）",
        "sys/screensaver\tnote\tcmd:feh\t屏保图片轮播",
        "sys/screensaver\tnote\tcmd:xset\t黑屏 / DPMS 控制",
    ]


def backend_doctor_check():
    configured = conf("locker_backend").get("locker_backend") or "auto"
    ok, msg = backend_check(configured)
    if not ok:
        return f"check\tbad\t{msg}\t改成可用值（omakase backend locker 查看）"
    if configured == "none":
        return ""
    ok, resolved, msg = backend_resolve(configured)
    if not ok:
        return (
            f"check\tbad\t{msg}\t安装缺失命令或调整 locker_backend（omakase backend locker 查看）"
        )
    if configured != "auto" and resolved != configured:
        return (
            f"check\tnote\tlocker_backend={configured} 当前不可用，运行时回退 {resolved}"
            "\t安装缺失命令或恢复默认 auto（omakase backend locker 查看）"
        )
    return ""


if __name__ == "__main__":
    if len(sys.argv) >= 3 and sys.argv[1] == "--sys-backend":
        action = sys.argv[2]
        args = sys.argv[3:]
        if action == "resolve":
            if args and args[0] == "--choices":
                backend_choices()
                sys.exit(0)
            value = args[0] if args else "auto"
            ok, msg = backend_check(value)
            if not ok:
                print(msg, file=sys.stderr)
                sys.exit(1)
            ok, resolved, msg = backend_resolve(value)
            if not ok:
                print(msg, file=sys.stderr)
                sys.exit(1)
            print(resolved)
            sys.exit(0)
        if action == "doctor":
            for line in backend_requires():
                print("dep\t" + line)
            check_line = backend_doctor_check()
            if check_line:
                print(check_line)
            sys.exit(0)
        print("sys/screensaver: 无效后端协议调用", file=sys.stderr)
        sys.exit(1)
    argv = set(sys.argv[1:])
    if {"-h", "--help"} & argv:
        print(
            "omakase sys-screensaver [--check] - 屏保兜底服务（实现 org.freedesktop.ScreenSaver；"
            "unit 用，前台运行；--check 出体检行）"
        )
        sys.exit(0)
    if "--check" in argv:
        for line in check():
            print(line)
        sys.exit(0)
    sys.exit(main())
