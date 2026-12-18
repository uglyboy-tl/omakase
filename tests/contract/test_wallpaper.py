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


def test_command_choices_lists_available_presets(run, box: Sandbox):
    """gsettings 在别的 DE 上也常装，但 gnome/cinnamon/mate 预设要按当前桌面过滤。"""
    env = {**box.bare_env(), "DISPLAY": ":0"}
    r = run("ui-wallpaper", "--choices", env=env).assert_rc(0)
    assert r.out_lines == ["@auto", "@none", "@feh"], r


def test_command_choices_keeps_current_desktop_preset(run, box: Sandbox):
    env = {**box.bare_env(), "DISPLAY": ":0", "XDG_CURRENT_DESKTOP": "gnome"}
    r = run("ui-wallpaper", "--choices", env=env).assert_rc(0)
    assert r.out_lines == ["@auto", "@none", "@feh", "@gnome"], r


def test_current_and_list(run, walls):
    env = {"WALLPAPER_DIR": walls["dir"], "WALLPAPER_CMD": "@feh"}
    run("ui-wallpaper", "evening", env=env).assert_rc(0)
    assert run("ui-wallpaper", "--current", env=env).out.strip() == "evening"
    # 运行前不查图片：只要目录在就列出来，能不能用由 doctor 报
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


def test_missing_style_and_style_without_images_exit_1(run, walls):
    env = {"WALLPAPER_DIR": walls["dir"]}
    r = run("ui-wallpaper", "nosuch", env=env).assert_rc(1)
    assert "不存在" in r.err, r
    r = run("ui-wallpaper", "nohour", env=env).assert_rc(1)
    assert "没有图片" in r.err, r


def test_missing_hour_falls_back_wrap_around(run, box: Sandbox, walls):
    """当前小时没有图时往前找并回绕，只要风格里有图就能用。"""
    style = Path(walls["dir"]) / "partial"
    style.mkdir()
    other = (int(current_hour()) + 1) % 24
    (style / f"{other}.jpg").write_text("later")
    env = {"WALLPAPER_DIR": walls["dir"], "WALLPAPER_CMD": "@feh"}
    run("ui-wallpaper", "partial", env=env).assert_rc(0)
    assert f"--bg-fill {style}/{other}.jpg" in " ".join(box.called()), box.called()


def test_preview_falls_back_when_noon_missing(run, walls):
    style = Path(walls["dir"]) / "partial"
    style.mkdir()
    (style / "9.png").write_text("nine")
    env = {"WALLPAPER_DIR": walls["dir"]}
    assert run("ui-wallpaper", "--preview", "partial", env=env).out.strip() == str(style / "9.png")


def test_none_backend_records_state_without_delivering(run, box: Sandbox, walls):
    env = {"WALLPAPER_DIR": walls["dir"], "WALLPAPER_CMD": "@none"}
    run("ui-wallpaper", "evening", env=env).assert_rc(0)
    assert (box.state / "omakase" / "wallpaper" / "current").read_text().strip() == "evening"
    assert box.called() == [], box.called()
    run("ui-wallpaper", "--refresh", env=env).assert_rc(2)


def test_auto_backend_uses_env_and_ignores_mixed_desktop(run, box: Sandbox, walls):
    gnome = {
        "WALLPAPER_DIR": walls["dir"],
        "WALLPAPER_CMD": "@auto",
        "XDG_CURRENT_DESKTOP": "gnome",
    }
    run("ui-wallpaper", "evening", env=gnome).assert_rc(0)
    assert any("gsettings set org.gnome.desktop.background" in c for c in box.called()), (
        box.called()
    )

    box.calls.unlink(missing_ok=True)
    mixed = {
        "WALLPAPER_DIR": walls["dir"],
        "WALLPAPER_CMD": "@auto",
        "XDG_CURRENT_DESKTOP": "GNOME:bspwm",
    }
    run("ui-wallpaper", "evening", env=mixed).assert_rc(0)
    assert any("--bg-fill" in c for c in box.called()), box.called()


def test_refresh_falls_back_to_first_builtin_style_when_selected_gone(run, box: Sandbox, walls):
    state = box.state / "omakase" / "wallpaper" / "current"
    state.parent.mkdir(parents=True, exist_ok=True)
    state.write_text("deleted-style\n")
    env = {"WALLPAPER_DIR": walls["dir"], "WALLPAPER_CMD": "@feh"}
    r = run("ui-wallpaper", "--refresh", env=env)
    r.assert_rc(0)
    assert state.read_text().strip() == "deleted-style"
    hour = int(current_hour())
    expected = Path(walls["dir"]) / "evening" / f"{hour}.jpg"
    if not expected.exists():
        expected = Path(walls["dir"]) / "evening" / "12.jpg"
    assert f"--bg-fill {expected}" in " ".join(box.called()), box.called()


def test_refresh_distinguishes_skip_from_failure(run, box: Sandbox, walls):
    env = {"WALLPAPER_DIR": walls["dir"], "WALLPAPER_CMD": "@feh"}
    # 还没选过风格：退 2（语义上正常的「无事可做」）
    run("ui-wallpaper", "--refresh", env=env).assert_rc(2)
    run("ui-wallpaper", "evening", env=env).assert_rc(0)
    run("ui-wallpaper", "--refresh", env=env).assert_rc(0)


def test_path_traversal_style_is_rejected(run, walls):
    env = {"WALLPAPER_DIR": walls["dir"]}
    run("ui-wallpaper", "../etc", env=env).assert_rc(1)


def test_source_dir_follows_current_and_falls_back_to_default(run, box: Sandbox, walls):
    env = {"WALLPAPER_DIR": walls["dir"], "WALLPAPER_CMD": "@feh"}
    # 没选过风格：给默认（按名字排第一个）风格目录
    assert run("ui-wallpaper", "--source", env=env).out.strip() == str(
        Path(walls["dir"]) / "evening"
    )
    run("ui-wallpaper", "evening", env=env).assert_rc(0)
    assert run("ui-wallpaper", "--source", env=env).out.strip() == str(
        Path(walls["dir"]) / "evening"
    )
    (box.state / "omakase" / "wallpaper" / "current").write_text("deleted\n")
    assert run("ui-wallpaper", "--source", env=env).out.strip() == str(
        Path(walls["dir"]) / "evening"
    )


def _user_dir(box: Sandbox, name: str) -> Path:
    return box.config / "omakase" / "wallpaper" / name


def _user_style(box: Sandbox, name: str, hour: int, ext: str = "jpg") -> Path:
    directory = _user_dir(box, name)
    directory.mkdir(parents=True, exist_ok=True)
    (directory / f"{hour}.{ext}").write_text("user")
    return directory


def test_user_style_merges_and_overrides_repo(run, box: Sandbox, walls):
    _user_style(box, "mine", int(current_hour()))
    _user_style(box, "evening", int(current_hour()))  # 同名覆盖仓库的 evening
    env = {"WALLPAPER_DIR": walls["dir"], "WALLPAPER_CMD": "@feh"}
    styles = run("ui-wallpaper", "--list", env=env).out_lines
    assert styles == ["evening", "mine", "nohour"], styles
    run("ui-wallpaper", "evening", env=env).assert_rc(0)
    assert f"--bg-fill {_user_dir(box, 'evening') / f'{current_hour()}.jpg'}" in " ".join(
        box.called()
    ), box.called()
    source = run("ui-wallpaper", "--source", env=env).out.strip()
    assert source == str(_user_dir(box, "evening")), source


def test_user_only_style_works_without_repo_counterpart(run, box: Sandbox, walls):
    _user_style(box, "mine", int(current_hour()))
    env = {"WALLPAPER_DIR": walls["dir"], "WALLPAPER_CMD": "@feh"}
    run("ui-wallpaper", "mine", env=env).assert_rc(0)
    assert str(_user_dir(box, "mine")) in " ".join(box.called()), box.called()
    preview = run("ui-wallpaper", "--preview", "mine", env=env).out.strip()
    assert preview == str(_user_dir(box, "mine") / f"{current_hour()}.jpg"), preview


def test_default_style_still_builtin_when_user_style_sorts_first(run, box: Sandbox, walls):
    # 用户目录里放一个排序更靠前的 aaa，默认回退仍应取内置的 evening
    _user_style(box, "aaa", 12)
    state = box.state / "omakase" / "wallpaper" / "current"
    state.parent.mkdir(parents=True, exist_ok=True)
    state.write_text("deleted\n")
    env = {"WALLPAPER_DIR": walls["dir"], "WALLPAPER_CMD": "@feh"}
    run("ui-wallpaper", "--refresh", env=env).assert_rc(0)
    assert str(Path(walls["dir"]) / "evening") in " ".join(box.called()), box.called()
