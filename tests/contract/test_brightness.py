"""亮度：三个后端的探测顺序、DDC 状态缓存、上下限夹取、失败时退 0 不报错。

ddcutil / brightnessctl / xbacklight 全是 stub（这台机器上有真的 ddcutil）。
"""

from __future__ import annotations

import os
import time

from support.omakase import Sandbox

SESSION = {"DISPLAY": ":0"}


def state_file(box: Sandbox):
    return box.cache / "omakase" / "brightness" / "current"


def save_state(box: Sandbox, percent: int, *, age: int = 0) -> None:
    path = state_file(box)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(str(percent))
    ts = int(time.time()) - age
    os.utime(path, (ts, ts))


def ddc_stub(script, box: Sandbox, *, percent: int = 60, fail: bool = False) -> None:
    """getvcp --terse 回 `VCP 10 C <cur> <max>`；setvcp 只记录。"""
    if fail:
        body = "exit 1\n"
    else:
        body = f"""case "$*" in
  *getvcp*) printf 'VCP 10 C {percent} 100\\n' ;;
esac
"""
    script("ddcutil", body + f'printf "ddcutil %s\\n" "$*" >> {box.calls}\n')


def wait_for_call(box: Sandbox, needle: str, timeout: float = 5.0) -> str:
    """亮度下发是后台子进程（ddcutil 一次 I2C 往返 ~300ms），要等它落地。"""
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        calls = box.called()
        if any(needle in call for call in calls):
            return " | ".join(calls)
        time.sleep(0.05)
    raise AssertionError(f"没等到 {needle!r}，实际调用：{box.called()}")


def test_ddcutil_is_preferred(run, box: Sandbox, script):
    ddc_stub(script, box, percent=60)
    assert run("brightness", "get").assert_rc(0).out == "60"
    assert state_file(box).read_text() == "60", "读到值要写缓存"
    calls = [call for call in box.called() if "getvcp" in call]
    assert len(calls) == 1, calls  # 探测读到的值要复用，不能同一次操作读两遍硬件


def test_fresh_cache_skips_the_i2c_probe(run, box: Sandbox, script):
    """缓存 30 秒内有效：连按时不该每次都付 300ms 的硬件往返。"""
    ddc_stub(script, box, percent=60)
    save_state(box, 42)
    assert run("brightness", "get").assert_rc(0).out == "42"
    assert not [call for call in box.called() if "getvcp" in call], box.called()


def test_stale_cache_triggers_probe(run, box: Sandbox, script):
    ddc_stub(script, box, percent=55)
    save_state(box, 42, age=120)
    assert run("brightness", "get").assert_rc(0).out == "55"


def test_step_up_writes_state_and_osd(run, box: Sandbox, script):
    ddc_stub(script, box, percent=60)
    save_state(box, 60)
    run("brightness", "up", env=SESSION).assert_rc(0)
    assert state_file(box).read_text() == "65", state_file(box).read_text()
    osd = [call for call in box.called() if call.startswith("notify-send")]
    assert osd and "int:value:65" in osd[-1], box.called()
    wait_for_call(box, "ddcutil --display") if False else wait_for_call(box, "setvcp 10 + 5")


def test_step_is_clamped_at_100_and_0(run, box: Sandbox, script):
    ddc_stub(script, box, percent=98)
    save_state(box, 98)
    run("brightness", "up", env=SESSION).assert_rc(0)
    assert state_file(box).read_text() == "100"
    ddc_stub(script, box, percent=3)
    save_state(box, 3)
    run("brightness", "down", env=SESSION).assert_rc(0)
    assert state_file(box).read_text() == "0"


def test_step_comes_from_config(run, box: Sandbox, script):
    box.write_conf("brightness_step=9\n")
    ddc_stub(script, box, percent=50)
    save_state(box, 50)
    run("brightness", "up", env=SESSION).assert_rc(0)
    wait_for_call(box, "setvcp 10 + 9")


def test_ddc_display_option_is_passed(run, box: Sandbox, script):
    box.write_conf("ddc_display=2\n")
    ddc_stub(script, box, percent=50)
    run("brightness", "get").assert_rc(0)
    assert "ddcutil --display 2 getvcp 10 --terse" in box.called(), box.called()


def test_ddcutil_read_failure_falls_back_to_brightnessctl(run, box: Sandbox, script):
    script("ddcutil", f'printf "ddcutil %s\\n" "$*" >> {box.calls}\nexit 1\n')
    script(
        "brightnessctl",
        f"""case "$1" in
  -m | --machine-readable) printf 'intel_backlight,backlight,75,75%%,100\\n' ;;
  set) ;;
esac
printf 'brightnessctl %s\\n' "$*" >> {box.calls}
""",
    )
    assert run("brightness", "get", env=SESSION).assert_rc(0).out == "75"
    calls = box.called()
    assert any(call.startswith("ddcutil ") for call in calls), calls
    assert any(call.startswith("brightnessctl -m") for call in calls), calls


def test_explicit_backend_read_failure_falls_back(script, run, box: Sandbox):
    script("ddcutil", f'printf "ddcutil %s\\n" "$*" >> {box.calls}\nexit 1\n')
    script(
        "brightnessctl",
        f"""case "$1" in
  -m | --machine-readable) printf 'intel_backlight,backlight,75,75%%,100\\n' ;;
esac
printf 'brightnessctl %s\\n' "$*" >> {box.calls}
""",
    )
    box.write_conf("brightness_backend=ddcutil\n")
    assert run("brightness", "get").assert_rc(0).out == "75"
    calls = box.called()
    assert any(call.startswith("ddcutil ") for call in calls), calls
    assert any(call.startswith("brightnessctl -m") for call in calls), calls


def test_doctor_reports_ddcutil_read_failure(sh, box: Sandbox, script):
    script("ddcutil", "exit 1\n")
    env = box.bare_env("brightnessctl", "xbacklight")
    r = sh("import sys/brightness\nsys_brightness_backend_doctor", env=env).assert_rc(0)
    assert "check\tnote\t亮度后端 ddcutil 已安装但读不出当前亮度" in r.out, r


def test_brightnessctl_fallback(run, box: Sandbox, script):
    script(
        "brightnessctl",
        f"""case "$1" in
  -m | --machine-readable) printf 'intel_backlight,backlight,75,75%%,100\\n' ;;
esac
printf 'brightnessctl %s\\n' "$*" >> {box.calls}
""",
    )
    env = {**SESSION, **box.bare_env("ddcutil", "xbacklight")}
    assert run("brightness", "get", env=env).assert_rc(0).out == "75"
    run("brightness", "down", env=env).assert_rc(0)
    assert "brightnessctl -q set 5%-" in box.called(), box.called()


def test_xbacklight_fallback(run, box: Sandbox, script):
    script("xbacklight", f'printf "xbacklight %s\\n" "$*" >> {box.calls}\nprintf "63.7\\n"\n')
    env = {**SESSION, **box.bare_env("ddcutil", "brightnessctl")}
    assert run("brightness", "get", env=env).assert_rc(0).out == "63"
    run("brightness", "up", env=env).assert_rc(0)
    assert "xbacklight +5" in box.called(), box.called()


def test_no_backend_exits_1(run, box: Sandbox, script):
    env = {**SESSION, **box.bare_env("ddcutil", "brightnessctl", "xbacklight")}
    r = run("brightness", "up", env=env).assert_rc(1)
    assert "后端都没法用" in r.err, r


def test_get_without_backend_exits_1(run, box: Sandbox):
    env = box.bare_env("ddcutil", "brightnessctl", "xbacklight")
    run("brightness", "get", env=env).assert_rc(1)


def test_failed_setvcp_clears_cache_and_notifies(run, box: Sandbox, script):
    """下发失败说明显示器拒绝或 ddcutil 报错：缓存不能留着骗下一次读取。"""
    ddc_stub(script, box, percent=60)
    save_state(box, 60)
    run("brightness", "up", env=SESSION).assert_rc(0)
    # 先等上一次后台下发跑完：否则它的缓存写入会晚于下面的清缓存，用例会 flaky
    wait_for_call(box, "setvcp")
    # 让 setvcp 失败
    script(
        "ddcutil",
        """[ "$1" = getvcp ] && printf 'VCP 10 C 60 100\\n'
exit 1
""",
    )
    save_state(box, 60)
    run("brightness", "up", env=SESSION).assert_rc(0)
    deadline = time.monotonic() + 15
    while time.monotonic() < deadline and state_file(box).exists():
        time.sleep(0.05)
    assert not state_file(box).exists(), "下发失败后缓存要清掉"


def test_configured_backend_is_used(script, run, box: Sandbox):
    ddc_stub(script, box, percent=60)
    script(
        "brightnessctl",
        f"""case "$1" in
  -m | --machine-readable) printf 'intel_backlight,backlight,75,75%%,100\\n' ;;
  set) ;;
esac
printf 'brightnessctl %s\\n' "$*" >> {box.calls}
""",
    )
    box.write_conf("brightness_backend=brightnessctl\n")
    assert run("brightness", "get").assert_rc(0).out == "75"
    run("brightness", "up", env=SESSION).assert_rc(0)
    calls = box.called()
    assert any(call.startswith("brightnessctl -q set") for call in calls), calls
    assert not any("getvcp" in call for call in calls), calls


def test_get_without_backend_reports_missing_dependency(run, box: Sandbox):
    env = box.bare_env("ddcutil", "brightnessctl", "xbacklight")
    r = run("brightness", "get", env=env).assert_rc(1)
    assert "亮度后端都没法用" in r.err, r
