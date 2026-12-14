"""截图：区域/全屏、保存与仅复制两条路径、取消不算错误、缺后端。

maim 与 xclip 都是 stub：这台机器上有真的 maim，忘了 stub 就会真的抓屏。
"""

from __future__ import annotations

import pytest

from support.omakase import Sandbox

SESSION = {"DISPLAY": ":0"}


@pytest.fixture
def shots(box: Sandbox) -> str:
    """截图目录指到沙盒。"""
    target = box.home / "shots"
    box.write_conf(f'screenshot_dir="{target}"\n')
    return str(target)


def maim_stub(script, box: Sandbox, *, exit_code: int = 0) -> None:
    script(
        "maim",
        f'printf "png-bytes"\nprintf "maim %s\\n" "$*" >> {box.calls}\nexit {exit_code}\n',
    )


def pngs(directory: str) -> list[str]:
    from pathlib import Path

    return sorted(p.name for p in Path(directory).glob("*.png"))


def test_missing_backend_exits_1(run, box: Sandbox):
    env = {**SESSION, **box.bare_env("maim")}
    run("screenshot", "region", env=env).assert_rc(1)
    # 键位触发时看不到 stderr，所以缺依赖要发一条 critical 通知
    critical = [call for call in box.called() if call.startswith("notify-send -u critical")]
    assert critical and "maim" in critical[-1], box.called()


def test_region_saves_and_copies(script, run, box: Sandbox, shots):
    maim_stub(script, box)
    run("screenshot", "region", env=SESSION).assert_rc(0)
    names = pngs(shots)
    assert len(names) == 1 and names[0].endswith(".png"), names
    calls = box.called()
    assert "maim -s" in calls, calls
    assert any(call.startswith("xclip -selection clipboard -t image/png") for call in calls), calls
    notify = [call for call in calls if call.startswith("notify-send")]
    assert notify and names[0] in notify[-1], calls


def test_full_saves_without_selection(script, run, box: Sandbox, shots):
    maim_stub(script, box)
    run("screenshot", "full", env=SESSION).assert_rc(0)
    assert any(call.strip() == "maim" for call in box.called()), box.called()
    assert not [call for call in box.called() if call.startswith("maim -s")], "全屏不该带区域选择"
    assert len(pngs(shots)) == 1


def test_copy_only_writes_clipboard(script, run, box: Sandbox, shots):
    maim_stub(script, box)
    run("screenshot", "copy", env=SESSION).assert_rc(0)
    calls = box.called()
    assert "maim -s" in calls, calls
    assert any(call.startswith("xclip -selection clipboard -t image/png") for call in calls), calls
    assert pngs(shots) == [], "仅复制的模式不该留文件"
    notify = [call for call in calls if call.startswith("notify-send")]
    assert notify and "已复制到剪贴板" in notify[-1], calls


def test_copy_full_uses_full_mode(script, run, box: Sandbox):
    maim_stub(script, box)
    run("screenshot", "copy-full", env=SESSION).assert_rc(0)
    assert any(call.strip() == "maim" for call in box.called()), box.called()
    assert not [call for call in box.called() if call.startswith("maim -s")], box.called()


@pytest.mark.parametrize("mode", ["region", "full"])
def test_cancel_is_not_an_error(script, run, box: Sandbox, shots, mode: str):
    """用户按 Esc 取消（maim 退非 0）：不留文件、不报错。"""
    maim_stub(script, box, exit_code=1)
    run("screenshot", mode, env=SESSION).assert_rc(0)
    assert pngs(shots) == []
    assert not [call for call in box.called() if call.startswith("xclip")]


def test_default_directory_when_unset(script, run, box: Sandbox):
    maim_stub(script, box)
    run("screenshot", "region", env=SESSION).assert_rc(0)
    expected = box.home / "Pictures" / "Screenshots"
    assert expected.is_dir() and len(list(expected.glob("*.png"))) == 1, list(
        expected.parent.iterdir()
    )


def test_unknown_mode_exits_1(run):
    run("screenshot", "bogus").assert_rc(1)
