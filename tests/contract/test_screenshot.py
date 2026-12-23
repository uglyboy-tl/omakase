"""截图：默认内置 X11 全屏、可配置外部工具、区域、取消不算错误。

python3 / maim 与其它截图工具都是 stub：这台机器上有真的 maim，忘了 stub 就会真的抓屏。
"""

from __future__ import annotations

from pathlib import Path

import pytest

from support.omakase import Sandbox

SESSION = {"DISPLAY": ":0"}


@pytest.fixture
def shots(box: Sandbox) -> Path:
    """截图目录指到沙盒。"""
    return box.home / "shots"


def configure(box: Sandbox, shots: Path, tool: str | None = None) -> None:
    lines = [f'screenshot_dir="{shots}"']
    if tool is not None:
        lines.append(f"screenshot_backend={tool}")
    box.write_conf("\n".join(lines) + "\n")


def pngs(directory: Path) -> list[str]:
    return sorted(p.name for p in directory.glob("*.png")) if directory.is_dir() else []


def maim_stub(script, box: Sandbox, *, exit_code: int = 0) -> None:
    script(
        "maim",
        f'printf "png-bytes"\nprintf "maim %s\\n" "$*" >> {box.calls}\nexit {exit_code}\n',
    )


def file_backend_stub(script, box: Sandbox, name: str, *, exit_code: int = 0) -> None:
    """文件型后端：最后参数是输出文件；退出码可控。"""
    script(
        name,
        f'printf "%s %s\\n" "{name}" "$*" >> {box.calls}\n'
        f"for last; do :; done\n"
        f'[ -n "$last" ] && printf "png-bytes" > "$last"\n'
        f"exit {exit_code}\n",
    )


def python_stub(script, box: Sandbox, *, exit_code: int = 0) -> None:
    script(
        "python3",
        f"""case "$*" in
  *x11_screenshot.py*)
    printf "python3 %s\\n" "$*" >> {box.calls}
    printf "png-bytes" > "$2"
    exit {exit_code}
    ;;
esac
exec /usr/bin/python3 "$@"
""",
    )


def critical_notifies(box: Sandbox) -> list[str]:
    return [call for call in box.called() if call.startswith("notify-send -u critical")]


def test_choices_lists_installed_backends(run, box: Sandbox):
    env = {**box.bare_env("maim"), **SESSION}
    r = run("sys-backend", "--list", "screenshot", env=env).assert_rc(0)
    assert r.out_lines == [
        "auto（当前：scrot）",
        "scrot",
        "gnome-screenshot",
        "xfce4-screenshooter",
        "builtin",
    ], r


def test_builtin_full_uses_x11_script(script, run, box: Sandbox, shots):
    configure(box, shots, "builtin")
    python_stub(script, box)
    run("screenshot", env=SESSION).assert_rc(0)
    calls = box.called()
    assert any(c.startswith("python3 ") and "x11_screenshot.py" in c for c in calls), calls
    names = pngs(shots)
    assert len(names) == 1 and names[0].endswith(".png"), names
    notify = [call for call in calls if call.startswith("notify-send")]
    assert notify and names[0] in notify[-1], calls


def test_builtin_region_falls_back_to_full(script, run, box: Sandbox, shots):
    configure(box, shots, "builtin")
    python_stub(script, box)
    run("screenshot", "region", env=SESSION).assert_rc(0)
    assert len(pngs(shots)) == 1
    calls = box.called()
    assert any(c.startswith("python3 ") and "x11_screenshot.py" in c for c in calls), calls
    assert not critical_notifies(box), calls
    notify = [call for call in calls if call.startswith("notify-send")]
    assert notify and "内置方案不支持区域截图" in notify[-1], calls


def test_builtin_failure_reports_error(script, run, box: Sandbox, shots):
    configure(box, shots, "builtin")
    python_stub(script, box, exit_code=1)
    r = run("screenshot", env=SESSION)
    r.assert_rc(1)
    assert not pngs(shots)
    critical = critical_notifies(box)
    assert critical and "截图失败" in critical[-1], box.called()


def test_maim_region_saves(script, run, box: Sandbox, shots):
    configure(box, shots, "maim")
    maim_stub(script, box)
    run("screenshot", "region", env=SESSION).assert_rc(0)
    names = pngs(shots)
    assert len(names) == 1 and names[0].endswith(".png"), names
    assert "maim -s" in box.called(), box.called()


def test_maim_full_saves_without_selection(script, run, box: Sandbox, shots):
    configure(box, shots, "maim")
    maim_stub(script, box)
    run("screenshot", "full", env=SESSION).assert_rc(0)
    calls = box.called()
    assert any(call.strip() == "maim" for call in calls), calls
    assert not [call for call in calls if call.startswith("maim -s")], "全屏不该带区域选择"
    assert len(pngs(shots)) == 1


@pytest.mark.parametrize(
    "tool,prefix",
    [
        ("scrot", "-s -o "),
        ("gnome-screenshot", "-a -f "),
        ("xfce4-screenshooter", "-r -s "),
    ],
)
def test_external_region_arguments(script, run, box: Sandbox, shots, tool: str, prefix: str):
    configure(box, shots, tool)
    file_backend_stub(script, box, tool)
    run("screenshot", "region", env=SESSION).assert_rc(0)
    call = next(c for c in box.called() if c.startswith(tool + " "))
    assert call.startswith(f"{tool} {prefix}"), call
    assert len(pngs(shots)) == 1


@pytest.mark.parametrize(
    "tool,prefix",
    [
        ("scrot", "-o "),
        ("gnome-screenshot", "-f "),
        ("xfce4-screenshooter", "-f -s "),
    ],
)
def test_external_full_arguments(script, run, box: Sandbox, shots, tool: str, prefix: str):
    configure(box, shots, tool)
    file_backend_stub(script, box, tool)
    run("screenshot", "full", env=SESSION).assert_rc(0)
    call = next(c for c in box.called() if c.startswith(tool + " "))
    assert call.startswith(f"{tool} {prefix}"), call
    assert len(pngs(shots)) == 1


def test_full_external_failure_reports_error(script, run, box: Sandbox, shots):
    configure(box, shots, "maim")
    maim_stub(script, box, exit_code=1)
    run("screenshot", "full", env=SESSION).assert_rc(1)
    assert not pngs(shots)
    critical = critical_notifies(box)
    assert critical and "maim" in critical[-1], box.called()


def test_cancel_is_not_an_error(script, run, box: Sandbox, shots):
    """用户按 Esc 取消（maim 退非 0）：不留文件、不报错。"""
    configure(box, shots, "maim")
    maim_stub(script, box, exit_code=1)
    run("screenshot", "region", env=SESSION).assert_rc(0)
    assert not pngs(shots)
    assert not critical_notifies(box), box.called()


def test_file_backend_cancel_is_not_an_error(script, run, box: Sandbox, shots):
    configure(box, shots, "xfce4-screenshooter")
    file_backend_stub(script, box, "xfce4-screenshooter", exit_code=1)
    run("screenshot", "region", env=SESSION).assert_rc(0)
    assert not pngs(shots)
    assert not critical_notifies(box), box.called()


def test_missing_configured_tool_falls_back_to_builtin(script, run, box: Sandbox, shots):
    configure(box, shots, "maim")
    python_stub(script, box)
    env = {**SESSION, **box.bare_env("maim", "scrot", "gnome-screenshot", "xfce4-screenshooter")}
    run("screenshot", env=env).assert_rc(0)
    calls = box.called()
    assert any(c.startswith("python3 ") and "x11_screenshot.py" in c for c in calls), calls
    assert len(pngs(shots)) == 1
    assert not critical_notifies(box), calls


def test_missing_configured_tool_with_region_falls_back(script, run, box: Sandbox, shots):
    configure(box, shots, "maim")
    python_stub(script, box)
    env = {**SESSION, **box.bare_env("maim", "scrot", "gnome-screenshot", "xfce4-screenshooter")}
    run("screenshot", "region", env=env).assert_rc(0)
    assert len(pngs(shots)) == 1
    calls = box.called()
    assert not critical_notifies(box), calls
    notify = [call for call in calls if call.startswith("notify-send")]
    assert (
        notify
        and "maim" in notify[-1]
        and "回退 builtin" in notify[-1]
        and "内置方案不支持区域截图" in notify[-1]
    ), calls


def test_unknown_tool_config_falls_back_to_builtin(script, run, box: Sandbox, shots):
    configure(box, shots, "bogus")
    python_stub(script, box)
    env = {**SESSION, **box.bare_env("maim", "scrot", "gnome-screenshot", "xfce4-screenshooter")}
    run("screenshot", env=env).assert_rc(0)
    calls = box.called()
    assert any(c.startswith("python3 ") and "x11_screenshot.py" in c for c in calls), calls
    assert len(pngs(shots)) == 1


def test_default_directory_when_unset(script, run, box: Sandbox):
    box.write_conf("screenshot_backend=maim\n")
    maim_stub(script, box)
    run("screenshot", "full", env=SESSION).assert_rc(0)
    expected = box.home / "Pictures" / "Screenshots"
    assert expected.is_dir() and len(list(expected.glob("*.png"))) == 1, list(
        expected.parent.iterdir()
    )


def test_unknown_mode_exits_1(run):
    run("screenshot", "bogus").assert_rc(1)
