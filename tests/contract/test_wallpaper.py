"""壁纸：后端只投递单图；ui-wallpaper 管风格、状态、选图、刷新与 --set-image。"""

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
    image = box.home / "pic.jpg"
    image.write_text("image")
    return {
        "dir": str(root),
        "file": str(style / f"{current_hour()}.jpg"),
        "preview": str(style / "12.jpg"),
        "image": str(image),
    }


# --- 后端投递（经 ui-wallpaper --set-image） ---------------------------------


def test_sys_wallpaper_command_is_removed(run):
    run("ui-wallpaper", "--set-image", "--help").assert_rc(1)


def test_unavailable_backend_fails_fast(run, box: Sandbox, walls):
    env = box.bare_env(
        "feh",
        "hsetroot",
        "nitrogen",
        "xwallpaper",
        "gsettings",
        "xfconf-query",
        "qdbus",
        "qdbus6",
        "pcmanfm",
        "pcmanfm-qt",
    )
    run("ui-wallpaper", "--available", env=env).assert_rc(1)
    run("ui-wallpaper", "--available").assert_rc(0)
    env = {**env, "WALLPAPER_DIR": walls["dir"]}
    run("ui-wallpaper", "--list", env=env).assert_rc(0)
    run("ui-wallpaper", "--set-image", walls["image"], env=env).assert_rc(1)


def test_command_choices_lists_available_presets(run, box: Sandbox):
    env = {**box.bare_env(), "DISPLAY": ":0"}
    r = run("sys-backend", "--list", "wallpaper", env=env).assert_rc(0)
    assert r.out_lines == ["auto（当前：feh）", "feh"], r


def test_command_choices_keeps_current_desktop_preset(run, box: Sandbox):
    env = {**box.bare_env(), "DISPLAY": ":0", "XDG_CURRENT_DESKTOP": "gnome"}
    r = run("sys-backend", "--list", "wallpaper", env=env).assert_rc(0)
    assert r.out_lines == ["auto（当前：gnome）", "feh", "gnome"], r


def test_backend_applies_image_without_writing_state(run, box: Sandbox, walls):
    box.write_conf("wallpaper_backend=feh\n")
    run("ui-wallpaper", "--set-image", walls["image"]).assert_rc(0)
    assert f"--bg-fill {walls['image']}" in " ".join(box.called()), box.called()
    assert not (box.state / "omakase" / "wallpaper").exists()


@pytest.mark.parametrize(
    "command,expected",
    [
        ("printf '%s|%s' one", "one|{file}"),
        ("printf '%s|%s' {img} one", "{file}|one"),
        ('printf "%s|%s" "{img}" one', "{file}|one"),
    ],
)
def test_backend_command_forms(run, box: Sandbox, walls, command: str, expected: str):
    env = {"OMAKASE_WALLPAPER_CMD": command}
    r = run("ui-wallpaper", "--set-image", walls["image"], env=env)
    r.assert_rc(0)
    assert r.out.startswith(expected.format(file=walls["image"])), r


def test_backend_command_chains_with_and(run, box: Sandbox, walls):
    marker = box.home / "chain.log"
    command = f'feh --bg-fill {{img}} && printf done >> "{marker}"'
    run(
        "ui-wallpaper", "--set-image", walls["image"], env={"OMAKASE_WALLPAPER_CMD": command}
    ).assert_rc(0)
    assert marker.read_text().strip() == "done"


def test_backend_image_path_with_ampersand(run, box: Sandbox):
    image = box.home / "a&b.jpg"
    image.write_text("x")
    r = run(
        "ui-wallpaper",
        "--set-image",
        str(image),
        env={"OMAKASE_WALLPAPER_CMD": 'printf "X%sY" "{img}"'},
    )
    r.assert_rc(0)
    assert r.out.startswith(f"X{image}Y"), r


def test_gnome_preset_sets_lock_screen_too(run, box: Sandbox, walls):
    box.write_conf("wallpaper_backend=gnome\n")
    env = {"XDG_CURRENT_DESKTOP": "gnome"}
    run("ui-wallpaper", "--set-image", walls["image"], env=env).assert_rc(0)
    calls = " ".join(box.called())
    assert f"file://{walls['image']}" in calls, calls
    assert "org.gnome.desktop.screensaver" in calls, calls


def test_unknown_preset_falls_back_to_auto(run, box: Sandbox, walls):
    box.write_conf("wallpaper_backend=nosuch\n")
    run("ui-wallpaper", "--set-image", walls["image"]).assert_rc(0)
    assert any("--bg-fill" in call for call in box.called()), box.called()


def test_backend_failure_exits_1(run, walls):
    env = {"OMAKASE_WALLPAPER_CMD": "false"}
    run("ui-wallpaper", "--set-image", walls["image"], env=env).assert_rc(1)


def test_backend_missing_image_exits_1(run, box: Sandbox):
    box.write_conf("wallpaper_backend=feh\n")
    r = run("ui-wallpaper", "--set-image", str(box.home / "missing.jpg")).assert_rc(1)
    assert "不存在" in r.err, r


def test_backend_none_config_falls_back_to_auto(run, box: Sandbox, walls):
    box.write_conf("wallpaper_backend=none\n")
    run("ui-wallpaper", "--set-image", walls["image"]).assert_rc(0)
    assert any("--bg-fill" in call for call in box.called()), box.called()
    assert not (box.state / "omakase" / "wallpaper").exists()


def test_auto_backend_uses_env_and_ignores_mixed_desktop(run, box: Sandbox, walls):
    gnome = {"XDG_CURRENT_DESKTOP": "gnome"}
    run("ui-wallpaper", "--set-image", walls["image"], env=gnome).assert_rc(0)
    assert any("gsettings set org.gnome.desktop.background" in c for c in box.called()), (
        box.called()
    )

    box.calls.unlink(missing_ok=True)
    mixed = {"XDG_CURRENT_DESKTOP": "GNOME:bspwm"}
    run("ui-wallpaper", "--set-image", walls["image"], env=mixed).assert_rc(0)
    assert any("--bg-fill" in c for c in box.called()), box.called()


# --- 动态层 ui-wallpaper ----------------------------------------------------


def test_dynamic_apply_writes_state_and_calls_backend(run, box: Sandbox, walls):
    box.write_conf("wallpaper_backend=feh\n")
    env = {"WALLPAPER_DIR": walls["dir"]}
    r = run("ui-wallpaper", "evening", env=env).assert_rc(0)
    state = box.state / "omakase" / "wallpaper" / "current"
    assert state.read_text().strip() == "evening", r
    assert f"--bg-fill {walls['file']}" in " ".join(box.called()), box.called()


def test_dynamic_current_and_list(run, box: Sandbox, walls):
    box.write_conf("wallpaper_backend=feh\n")
    env = {"WALLPAPER_DIR": walls["dir"]}
    run("ui-wallpaper", "evening", env=env).assert_rc(0)
    assert run("ui-wallpaper", "--current", env=env).out.strip() == "evening"
    assert run("ui-wallpaper", "--list", env=env).out_lines == ["evening", "nohour"]


def test_dynamic_previews_lists_styles_with_paths(run, walls):
    env = {"WALLPAPER_DIR": walls["dir"]}
    r = run("ui-wallpaper", "--preview", "all", env=env).assert_rc(0).assert_no_crash()
    rows = dict(line.split("\t") for line in r.out_lines if "\t" in line)
    assert rows.get("evening") == walls["preview"], rows
    assert "nohour" not in rows, rows


def test_dynamic_preview_takes_noon_image(run, walls):
    env = {"WALLPAPER_DIR": walls["dir"]}
    assert run("ui-wallpaper", "--preview", "evening", env=env).out == walls["preview"] + "\n"
    assert run("ui-wallpaper", "--preview", "nosuch", env=env).assert_rc(0).out == ""


def test_style_name_with_space(run, box: Sandbox, walls):
    style = Path(walls["dir"]) / "sp ace"
    style.mkdir()
    (style / f"{current_hour()}.jpg").write_text("now")
    box.write_conf("wallpaper_backend=feh\n")
    env = {"WALLPAPER_DIR": walls["dir"]}
    run("ui-wallpaper", "sp ace", env=env).assert_rc(0)
    assert f"--bg-fill {style}/{current_hour()}.jpg" in " ".join(box.called()), box.called()


def test_style_name_with_ampersand(run, box: Sandbox, walls):
    style = Path(walls["dir"]) / "a&b"
    style.mkdir()
    (style / f"{current_hour()}.jpg").write_text("now")
    marker = box.home / "amp.log"
    cmd = f'printf "X%sY" "{{img}}" > "{marker}"'
    env = {"WALLPAPER_DIR": walls["dir"], "OMAKASE_WALLPAPER_CMD": cmd}
    run("ui-wallpaper", "a&b", env=env).assert_rc(0)
    assert marker.read_text() == f"X{style / f'{current_hour()}.jpg'}Y"


def test_missing_style_and_style_without_images_exit_1(run, walls):
    env = {"WALLPAPER_DIR": walls["dir"]}
    r = run("ui-wallpaper", "nosuch", env=env).assert_rc(1)
    assert "不存在" in r.err, r
    r = run("ui-wallpaper", "nohour", env=env).assert_rc(1)
    assert "没有图片" in r.err, r


def test_missing_hour_falls_back_wrap_around(run, box: Sandbox, walls):
    style = Path(walls["dir"]) / "partial"
    style.mkdir()
    other = (int(current_hour()) + 1) % 24
    (style / f"{other}.jpg").write_text("later")
    box.write_conf("wallpaper_backend=feh\n")
    env = {"WALLPAPER_DIR": walls["dir"]}
    run("ui-wallpaper", "partial", env=env).assert_rc(0)
    assert f"--bg-fill {style}/{other}.jpg" in " ".join(box.called()), box.called()


def test_preview_falls_back_when_noon_missing(run, walls):
    style = Path(walls["dir"]) / "partial"
    style.mkdir()
    (style / "9.png").write_text("nine")
    env = {"WALLPAPER_DIR": walls["dir"]}
    assert run("ui-wallpaper", "--preview", "partial", env=env).out.strip() == str(style / "9.png")


def test_dynamic_unknown_backend_falls_back_to_auto(run, box: Sandbox, walls):
    box.write_conf("wallpaper_backend=none\n")
    env = {"WALLPAPER_DIR": walls["dir"]}
    run("ui-wallpaper", "evening", env=env).assert_rc(0)
    assert any("--bg-fill" in call for call in box.called()), box.called()


def test_dynamic_auto_backend_uses_env_and_ignores_mixed_desktop(run, box: Sandbox, walls):
    gnome = {"WALLPAPER_DIR": walls["dir"], "XDG_CURRENT_DESKTOP": "gnome"}
    run("ui-wallpaper", "evening", env=gnome).assert_rc(0)
    assert any("gsettings set org.gnome.desktop.background" in c for c in box.called()), (
        box.called()
    )

    box.calls.unlink(missing_ok=True)
    mixed = {"WALLPAPER_DIR": walls["dir"], "XDG_CURRENT_DESKTOP": "GNOME:bspwm"}
    run("ui-wallpaper", "evening", env=mixed).assert_rc(0)
    assert any("--bg-fill" in c for c in box.called()), box.called()


def test_refresh_falls_back_to_first_builtin_style_when_selected_gone(run, box: Sandbox, walls):
    state = box.state / "omakase" / "wallpaper" / "current"
    state.parent.mkdir(parents=True, exist_ok=True)
    state.write_text("deleted-style\n")
    box.write_conf("wallpaper_backend=feh\n")
    env = {"WALLPAPER_DIR": walls["dir"]}
    r = run("ui-wallpaper", "--refresh", env=env)
    r.assert_rc(0)
    assert state.read_text().strip() == "deleted-style"
    hour = int(current_hour())
    expected = Path(walls["dir"]) / "evening" / f"{hour}.jpg"
    if not expected.exists():
        expected = Path(walls["dir"]) / "evening" / "12.jpg"
    assert f"--bg-fill {expected}" in " ".join(box.called()), box.called()


def test_refresh_distinguishes_skip_from_failure(run, box: Sandbox, walls):
    box.write_conf("wallpaper_backend=feh\n")
    env = {"WALLPAPER_DIR": walls["dir"]}
    run("ui-wallpaper", "--refresh", env=env).assert_rc(2)
    run("ui-wallpaper", "evening", env=env).assert_rc(0)
    run("ui-wallpaper", "--refresh", env=env).assert_rc(0)


def test_path_traversal_style_is_rejected(run, walls):
    env = {"WALLPAPER_DIR": walls["dir"]}
    run("ui-wallpaper", "../etc", env=env).assert_rc(1)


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
    box.write_conf("wallpaper_backend=feh\n")
    env = {"WALLPAPER_DIR": walls["dir"]}
    styles = run("ui-wallpaper", "--list", env=env).out_lines
    assert styles == ["evening", "mine", "nohour"], styles
    run("ui-wallpaper", "evening", env=env).assert_rc(0)
    assert f"--bg-fill {_user_dir(box, 'evening') / f'{current_hour()}.jpg'}" in " ".join(
        box.called()
    ), box.called()


def test_user_only_style_works_without_repo_counterpart(run, box: Sandbox, walls):
    _user_style(box, "mine", int(current_hour()))
    box.write_conf("wallpaper_backend=feh\n")
    env = {"WALLPAPER_DIR": walls["dir"]}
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
    box.write_conf("wallpaper_backend=feh\n")
    env = {"WALLPAPER_DIR": walls["dir"]}
    run("ui-wallpaper", "--refresh", env=env).assert_rc(0)
    assert str(Path(walls["dir"]) / "evening") in " ".join(box.called()), box.called()
