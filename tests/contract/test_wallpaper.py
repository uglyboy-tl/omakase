"""壁纸：风格发现、后端命令展开、状态文件、刷新区分「跳过」与「失败」。

图源目录用 WALLPAPER_DIR 指到沙盒，按小时取图的逻辑用真实当前小时（不 mock date）。
"""

from __future__ import annotations

import subprocess
from pathlib import Path

import pytest

from support.omakase import Sandbox


def current_hour() -> str:
    return subprocess.run(
        ["date", "+%-H"], text=True, capture_output=True, check=True
    ).stdout.strip()


@pytest.fixture
def walls(box: Sandbox) -> dict[str, str]:
    root = box.home / "walls"
    style = root / "evening"
    style.mkdir(parents=True)
    (style / f"{current_hour()}.jpg").write_text("now")
    (style / "12.jpg").write_text("noon")
    empty = root / "nohour"
    empty.mkdir()
    return {
        "dir": str(root),
        "file": str(style / f"{current_hour()}.jpg"),
        "preview": str(style / "12.jpg"),
    }


def test_apply_writes_state_and_calls_backend(run, box: Sandbox, walls, stub):
    env = {"WALLPAPER_DIR": walls["dir"], "WALLPAPER_CMD": "@feh"}
    r = run("ui-wallpaper", "evening", env=env).assert_rc(0)
    state = box.state / "omakase" / "wallpaper" / "current"
    assert state.read_text().strip() == "evening", r
    assert f"--bg-fill {walls['file']}" in " ".join(box.called()), box.called()


def test_current_and_list(run, walls):
    env = {"WALLPAPER_DIR": walls["dir"], "WALLPAPER_CMD": "@feh"}
    run("ui-wallpaper", "evening", env=env).assert_rc(0)
    assert run("ui-wallpaper", "--current", env=env).out.strip() == "evening"
    assert run("ui-wallpaper", "--list", env=env).out_lines == ["evening", "nohour"]


def test_previews_lists_styles_with_paths(run, walls):
    """菜单图标列靠一次调用取全；没有图的风格不出现在列表里。"""
    env = {"WALLPAPER_DIR": walls["dir"]}
    r = run("ui-wallpaper", "--preview", "all", env=env).assert_rc(0).assert_no_crash()
    rows = dict(line.split("\t") for line in r.out_lines if "\t" in line)
    assert rows.get("evening") == walls["preview"], rows
    assert "nohour" not in rows, rows


def test_preview_takes_noon_image(run, walls):
    env = {"WALLPAPER_DIR": walls["dir"]}
    assert run("ui-wallpaper", "--preview", "evening", env=env).out == walls["preview"]
    # 风格不存在时没有预览，也不报错
    assert run("ui-wallpaper", "--preview", "nosuch", env=env).assert_rc(0).out == ""


@pytest.mark.parametrize(
    "command,expected",
    [
        # 不写占位符：图片作为最后一个参数追加
        ("printf '%s|%s' one", "one|{file}"),
        # 写了占位符：原位代入
        ("printf '%s|%s' {img} one", "{file}|one"),
        # 占位符外自己加引号：一样原位代入
        ('printf "%s|%s" "{img}" one', "{file}|one"),
    ],
)
def test_backend_command_forms(run, walls, command: str, expected: str):
    r = run(
        "ui-wallpaper", "evening", env={"WALLPAPER_DIR": walls["dir"], "WALLPAPER_CMD": command}
    )
    r.assert_rc(0)
    assert r.out.startswith(expected.format(file=walls["file"])), r


def test_backend_command_chains_with_and(run, box: Sandbox, walls):
    marker = box.home / "chain.log"
    command = f'feh --bg-fill {{img}} && printf done >> "{marker}"'
    env = {"WALLPAPER_DIR": walls["dir"], "WALLPAPER_CMD": command}
    run("ui-wallpaper", "evening", env=env).assert_rc(0)
    assert marker.read_text().strip() == "done"


def test_style_name_with_space(run, box: Sandbox, walls):
    style = Path(walls["dir"]) / "sp ace"
    style.mkdir()
    (style / f"{current_hour()}.jpg").write_text("now")
    env = {"WALLPAPER_DIR": walls["dir"], "WALLPAPER_CMD": "@feh"}
    run("ui-wallpaper", "sp ace", env=env).assert_rc(0)
    assert f"--bg-fill {style}/{current_hour()}.jpg" in " ".join(box.called()), box.called()


def test_style_name_with_ampersand(run, walls):
    """路径里的 & 不能被当成 sed 的匹配文本。"""
    style = Path(walls["dir"]) / "a&b"
    style.mkdir()
    (style / f"{current_hour()}.jpg").write_text("now")
    env = {"WALLPAPER_DIR": walls["dir"], "WALLPAPER_CMD": 'printf "X%sY" "{img}"'}
    r = run("ui-wallpaper", "a&b", env=env).assert_rc(0)
    assert r.out.startswith(f"X{style / f'{current_hour()}.jpg'}Y"), r


def test_gnome_preset_sets_lock_screen_too(run, box: Sandbox, walls):
    env = {"WALLPAPER_DIR": walls["dir"], "WALLPAPER_CMD": "@gnome"}
    run("ui-wallpaper", "evening", env=env).assert_rc(0)
    calls = " ".join(box.called())
    assert f"file://{walls['file']}" in calls, calls
    assert "org.gnome.desktop.screensaver" in calls, calls


def test_unknown_preset_exits_1(run, walls):
    env = {"WALLPAPER_DIR": walls["dir"], "WALLPAPER_CMD": "@nosuch"}
    run("ui-wallpaper", "evening", env=env).assert_rc(1)


def test_backend_failure_exits_1(run, walls):
    env = {"WALLPAPER_DIR": walls["dir"], "WALLPAPER_CMD": "false"}
    run("ui-wallpaper", "evening", env=env).assert_rc(1)


def test_missing_style_and_missing_hour_exit_1(run, walls):
    env = {"WALLPAPER_DIR": walls["dir"]}
    run("ui-wallpaper", "nosuch", env=env).assert_rc(1)
    r = run("ui-wallpaper", "nohour", env=env).assert_rc(1)
    assert f"{current_hour()} 点的图" in r.err, r


def test_refresh_distinguishes_skip_from_failure(run, box: Sandbox, walls):
    env = {"WALLPAPER_DIR": walls["dir"], "WALLPAPER_CMD": "@feh"}
    # 还没选过风格：退 2（语义上正常的「无事可做」）
    run("ui-wallpaper", "--refresh", env=env).assert_rc(2)
    run("ui-wallpaper", "evening", env=env).assert_rc(0)
    run("ui-wallpaper", "--refresh", env=env).assert_rc(0)


def test_path_traversal_style_is_rejected(run, walls):
    env = {"WALLPAPER_DIR": walls["dir"]}
    run("ui-wallpaper", "../etc", env=env).assert_rc(1)
