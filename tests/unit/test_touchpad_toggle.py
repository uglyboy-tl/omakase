"""touchpad 开关：xinput 设备名识别与 enable/disable 调用。"""

from __future__ import annotations

from pathlib import Path

TOGGLE = "$OMAKASE_HOME/plugins/touchpad/toggle"


def fake_xinput(box, devices: list[str]) -> Path:
    names = "\\n".join(devices)
    body = f"""case "$1" in
  list)
    if [ "$2" = --name-only ]; then
      printf '{names}\\n'
    elif [ "$2" = --id-only ]; then
      case "$3" in
        *[Tt]ouch[Pp]ad*|*触摸板*|*触控板*) printf '12\\n' ;;
        *) exit 1 ;;
      esac
    fi
    ;;
  list-props)
    printf '\\tDevice Enabled (123):\\t%s\\n' "${{XINPUT_ENABLED:-1}}"
    ;;
  enable|disable)
    printf 'xinput %s %s\\n' "$1" "$2" >> {box.calls}
    ;;
esac
"""
    path = box.bin / "xinput"
    path.write_text("#!/usr/bin/env bash\n" + body)
    path.chmod(0o755)
    return path


def test_enable_finds_touchpad(sh, box):
    fake_xinput(box, ["Virtual core pointer", "SynPS/2 Synaptics TouchPad"])
    sh(f"{TOGGLE} 1").assert_rc(0)
    assert "xinput enable 12" in box.called()


def test_disable_finds_touchpad(sh, box):
    fake_xinput(box, ["Virtual core pointer", "ELAN0603:00 04F3:300F Touchpad"])
    sh(f"{TOGGLE} 0").assert_rc(0)
    assert "xinput disable 12" in box.called()


def test_enable_matches_chinese_device_name(sh, box):
    fake_xinput(box, ["Virtual core pointer", "SYNA 触摸板"])
    sh(f"{TOGGLE} 1").assert_rc(0)
    assert "xinput enable 12" in box.called()


def test_enable_fails_without_touchpad(sh, box):
    fake_xinput(box, ["Virtual core pointer"])
    r = sh(f"{TOGGLE} 1")
    assert r.rc == 1, r


def test_disable_without_touchpad_is_ok(sh, box):
    # 登录重放关状态时设备不在，不该把 session 弄失败
    fake_xinput(box, ["Virtual core pointer"])
    sh(f"{TOGGLE} 0").assert_rc(0)


def test_status_reads_device_enabled(sh, box):
    fake_xinput(box, ["Virtual core pointer", "SynPS/2 Synaptics TouchPad"])
    assert sh(f"{TOGGLE} status").out.strip() == "1"
    assert sh(f"{TOGGLE} status", env={"XINPUT_ENABLED": "0"}).out.strip() == "0"


def test_status_fails_without_touchpad(sh, box):
    fake_xinput(box, ["Virtual core pointer"])
    assert sh(f"{TOGGLE} status").rc == 1
