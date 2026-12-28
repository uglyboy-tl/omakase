"""开关面：插件目录里的 toggle 文件即声明；requires 由脚本自己答。

状态默认关，只有 toggle 返回 0 才落盘；登录时按状态重放。
"""

from __future__ import annotations

import pytest

from support.omakase import Sandbox

PRELUDE = "import plugin/toggle plugin/validate\n"

PLAIN = '#!/bin/sh\ncase "${1:-}" in requires) exit 0 ;; 0|1) exit 0 ;; esac\n'
GHOST = '#!/bin/sh\ncase "${1:-}" in requires) echo "definitely_missing also_missing" ;; 0|1) exit 0 ;; esac\n'
BROKEN = '#!/bin/sh\ncase "${1:-}" in 0|1) echo boom >&2; exit 1 ;; esac\n'


@pytest.fixture
def toggles(box: Sandbox) -> dict[str, str]:
    root = box.root / "plugins"
    root.mkdir()

    def plugin(pid: str, body: str | None, conf: str = "") -> None:
        directory = root / pid
        directory.mkdir()
        (directory / "plugin.conf").write_text(conf or f"id={pid}\nname={pid}\nbin=impl\n")
        (directory / "impl").write_text("#!/bin/sh\nexit 0\n")
        (directory / "impl").chmod(0o755)
        if body is not None:
            (directory / "toggle").write_text(body)
            (directory / "toggle").chmod(0o755)

    plugin("plain", PLAIN, "id=plain\nname=普通开关\nbin=impl\n")
    plugin("ghost", GHOST, "id=ghost\nname=缺依赖\nbin=impl\n")
    plugin("broken", BROKEN)
    plugin("empty", None, "id=empty\nname=空插件\nbin=impl\n")
    user = box.root / "user-plugins"
    user.mkdir()
    repo = box.root / "none"
    repo.mkdir()
    return {
        "PLUGINS_REPO_DIR": str(root),
        "PLUGINS_USER_DIR": str(user),
        "PLUGINS_CONF": str(box.root / "plugins.conf"),
        "PLUGIN_TOGGLE_DIR": str(box.root / "toggle-state"),
    }


def test_only_plugins_with_toggle_are_listed(sh, toggles):
    r = sh(f"{PRELUDE}_toggle_list", env=toggles).assert_rc(0)
    ids = [line.split("\t")[0] for line in r.out_lines]
    # ghost 缺依赖、empty 没有 toggle 文件：都不在列；broken 只是脚本会失败，照样列出来
    assert ids == ["broken", "plain"], ids


def test_list_is_three_columns(sh, toggles):
    r = sh(f"{PRELUDE}_toggle_list", env=toggles).assert_rc(0)
    assert "plain\t普通开关\t0" in r.out_lines, r.out


def test_state_defaults_to_off(sh, toggles):
    r = sh(f"{PRELUDE}_toggle_read_state plain\nprintf '%s' \"$_TOGGLE_STATE\"", env=toggles)
    assert r.out == "0", r


def test_requires_comes_from_the_toggle_script(sh, toggles):
    code = f"""{PRELUDE}
plugin_find ghost
_toggle_check_deps
printf '%s' "$_TOGGLE_MISSING"
"""
    r = sh(code, env=toggles).assert_rc(0)
    assert r.out == "definitely_missing also_missing", r
    code = f"{PRELUDE}plugin_find plain\n_toggle_check_deps\nprintf '%s' \"$_TOGGLE_MISSING\""
    assert sh(code, env=toggles).out == ""


def test_cannot_enable_with_missing_deps(sh, toggles, box: Sandbox):
    r = sh(f"{PRELUDE}_toggle_set ghost 1", env=toggles).assert_rc(1)
    assert "definitely_missing also_missing" in r.err + r.out, r
    assert not (box.root / "toggle-state" / "ghost.toggle").exists()
    # 关总是允许的
    sh(f"{PRELUDE}_toggle_set ghost 0", env=toggles).assert_rc(0)


def test_script_failure_does_not_write_state(sh, toggles, box: Sandbox):
    sh(f"{PRELUDE}_toggle_set broken 1", env=toggles).assert_rc(1)
    assert not (box.root / "toggle-state" / "broken.toggle").exists()


def test_set_then_flip(sh, toggles):
    sh(f"{PRELUDE}_toggle_set plain 1", env=toggles).assert_rc(0)
    state = sh(f"{PRELUDE}_toggle_read_state plain\nprintf '%s' \"$_TOGGLE_STATE\"", env=toggles)
    assert state.out == "1", state
    sh(f"{PRELUDE}_toggle_flip plain", env=toggles).assert_rc(0)
    state = sh(f"{PRELUDE}_toggle_read_state plain\nprintf '%s' \"$_TOGGLE_STATE\"", env=toggles)
    assert state.out == "0", state


def test_status_syncs_into_state_in_background_with_interval(sh, toggles, box: Sandbox):
    repo = box.root / "plugins"
    real = box.root / "real-state"
    real.write_text("1\n")
    hw = repo / "hw"
    hw.mkdir()
    (hw / "plugin.conf").write_text("id=hw\nname=硬件开关\nbin=impl\n")
    (hw / "impl").write_text("#!/bin/sh\nexit 0\n")
    (hw / "impl").chmod(0o755)
    (hw / "toggle").write_text(
        f'#!/bin/sh\ncase "${{1:-}}" in requires) echo "@status" ;; status) cat {real} ;; 0) printf "0\\n" > {real} ;; 1) printf "1\\n" > {real} ;; esac\n'
    )
    (hw / "toggle").chmod(0o755)

    r = sh(f"{PRELUDE}_toggle_list\nwait\n_toggle_list", env=toggles).assert_rc(0)
    hw_states = [line.split("\t")[2] for line in r.out_lines if line.startswith("hw\t")]
    assert hw_states == ["0", "1"], r.out
    # 间隔内再次 --list 不重复查询：真实状态改成 0，存档仍保持 1
    state_file = box.root / "toggle-state" / "hw.toggle"
    real.write_text("0\n")
    throttled = sh(f"{PRELUDE}_toggle_list\nwait", env=toggles).assert_rc(0)
    assert state_file.read_text().strip() == "1", throttled.out
    synced = sh(
        f"{PRELUDE}_toggle_list\nwait", env={**toggles, "TOGGLE_SYNC_SECONDS": "0"}
    ).assert_rc(0)
    assert state_file.read_text().strip() == "0", synced.out
    # 翻转只看 .toggle（存档 0 -> 设 1），不再查真实状态：真实文件仍保持 1 说明没执行 0
    state_file.write_text("0\n")
    real.write_text("1\n")
    sh(f"{PRELUDE}_toggle_flip hw", env=toggles).assert_rc(0)
    assert real.read_text().strip() == "1"
    assert state_file.read_text().strip() == "1"


def test_status_times_out(sh, toggles, box: Sandbox):
    repo = box.root / "plugins"
    slow = repo / "slow"
    slow.mkdir()
    (slow / "plugin.conf").write_text("id=slow\nname=慢开关\nbin=impl\n")
    (slow / "impl").write_text("#!/bin/sh\nexit 0\n")
    (slow / "impl").chmod(0o755)
    (slow / "toggle").write_text(
        '#!/bin/sh\ncase "${1:-}" in requires) echo "@status" ;; status) exec /bin/sleep 5 ;; esac\n'
    )
    (slow / "toggle").chmod(0o755)
    r = sh(
        f"{PRELUDE}plugin_toggle_status {slow}",
        env={**toggles, "TOGGLE_STATUS_TIMEOUT": "0.1"},
    )
    assert r.rc == 1, r


def test_apply_all_only_replays_enabled(sh, toggles, box: Sandbox):
    log = box.root / "apply.log"
    repo = box.root / "plugins"
    marked = repo / "marked"
    marked.mkdir()
    (marked / "plugin.conf").write_text("id=marked\nname=标记\nbin=impl\n")
    (marked / "impl").write_text("#!/bin/sh\nexit 0\n")
    (marked / "toggle").write_text(
        '#!/bin/sh\ncase "${1:-}" in requires) exit 0 ;; 0|1) printf "%s\\n" "$1" >> "$MARK_LOG" ;; esac\n'
    )
    for name in ("impl", "toggle"):
        (marked / name).chmod(0o755)
    env = {**toggles, "MARK_LOG": str(log)}
    sh(f"{PRELUDE}_toggle_set marked 1\n_toggle_set plain 0", env=env).assert_rc(0)
    log.unlink(missing_ok=True)  # 上面那次 set 也会记一行，重放只看之后的
    sh(f"{PRELUDE}plugin_toggle_apply_all settle", env=env).assert_rc(0)
    assert log.read_text().splitlines() == ["1"], log.read_text()


def test_apply_all_skips_disabled_user_plugin(sh, toggles, box: Sandbox):
    log = box.root / "apply-user.log"
    user = box.root / "user-plugins"
    outsider = user / "outsider"
    outsider.mkdir()
    (outsider / "plugin.conf").write_text("id=outsider\nname=用户插件\nbin=impl\n")
    (outsider / "impl").write_text("#!/bin/sh\nexit 0\n")
    (outsider / "toggle").write_text(
        '#!/bin/sh\ncase "${1:-}" in requires) exit 0 ;; 0|1) printf "%s\\n" "$1" >> "$MARK_LOG" ;; esac\n'
    )
    for name in ("impl", "toggle"):
        (outsider / name).chmod(0o755)
    (box.root / "toggle-state").mkdir(exist_ok=True)
    (box.root / "toggle-state" / "outsider.toggle").write_text("1\n")
    env = {**toggles, "MARK_LOG": str(log)}
    sh(f"{PRELUDE}plugin_toggle_apply_all settle", env=env).assert_rc(0)
    assert not log.exists()

    (box.root / "plugins.conf").write_text("enabled=outsider\n")
    sh(f"{PRELUDE}plugin_toggle_apply_all settle", env=env).assert_rc(0)
    assert log.read_text().splitlines() == ["1"], log.read_text()


def test_apply_removed_from_toggle_cli(run):
    r = run("plugin", "toggle", "--apply", "plain")
    assert r.rc != 0
    assert "未知选项" in r.err + r.out or "用法" in r.err + r.out, r


def test_list_removed_from_toggle_cli(run):
    r = run("plugin", "toggle", "--list")
    assert r.rc != 0
    assert "未知选项" in r.err + r.out, r


def test_validate_rejects_non_executable_toggle(sh, toggles, box: Sandbox):
    directory = box.root / "plugins" / "noexec"
    directory.mkdir()
    (directory / "plugin.conf").write_text("id=noexec\nname=Noexec\nbin=impl\n")
    (directory / "impl").write_text("#!/bin/sh\nexit 0\n")
    (directory / "impl").chmod(0o755)
    (directory / "toggle").write_text("#!/bin/sh\nexit 0\n")
    r = sh(f"{PRELUDE}plugin_validate noexec", env=toggles)
    assert "toggle 不可执行" in r.out + r.err, r


def test_validate_rejects_broken_requires(sh, toggles, box: Sandbox):
    directory = box.root / "plugins" / "badtoggle"
    directory.mkdir()
    (directory / "plugin.conf").write_text("id=badtoggle\nname=Bad\nbin=impl\n")
    (directory / "impl").write_text("#!/bin/sh\nexit 0\n")
    (directory / "impl").chmod(0o755)
    (directory / "toggle").write_text("#!/bin/sh\nexit 3\n")
    (directory / "toggle").chmod(0o755)
    r = sh(f"{PRELUDE}plugin_validate badtoggle", env=toggles)
    assert "requires 返回非 0" in r.out + r.err, r


def test_third_party_toggle_requires_enable(sh, toggles, box: Sandbox):
    user = box.root / "user-plugins"
    third = user / "third"
    third.mkdir()
    (third / "plugin.conf").write_text("id=third\nname=第三方\nbin=impl\n")
    (third / "impl").write_text("#!/bin/sh\nexit 0\n")
    (third / "impl").chmod(0o755)
    (third / "toggle").write_text(PLAIN)
    (third / "toggle").chmod(0o755)
    sh(f"{PRELUDE}_toggle_set third 1", env=toggles).assert_rc(1)


def test_disabled_user_toggle_is_not_listed(sh, toggles, box: Sandbox):
    user = box.root / "user-plugins"
    third = user / "third"
    third.mkdir()
    (third / "plugin.conf").write_text("id=third\nname=第三方\nbin=impl\n")
    (third / "impl").write_text("#!/bin/sh\nexit 0\n")
    (third / "impl").chmod(0o755)
    (third / "toggle").write_text(PLAIN)
    (third / "toggle").chmod(0o755)
    r = sh(f"{PRELUDE}_toggle_list", env=toggles).assert_rc(0)
    assert "third" not in [line.split("\t")[0] for line in r.out_lines], r.out
    (box.root / "plugins.conf").write_text("enabled=third\n")
    r = sh(f"{PRELUDE}_toggle_list", env=toggles).assert_rc(0)
    assert "third" in [line.split("\t")[0] for line in r.out_lines], r.out


def test_validate_rejects_uncovered_plugin_requires(sh, toggles, box: Sandbox):
    directory = box.root / "plugins" / "partial"
    directory.mkdir()
    (directory / "plugin.conf").write_text("id=partial\nname=Partial\nrequires=needed\nbin=impl\n")
    (directory / "impl").write_text("#!/bin/sh\nexit 0\n")
    (directory / "impl").chmod(0o755)
    (directory / "toggle").write_text(
        '#!/bin/sh\ncase "${1:-}" in requires) echo other ;; 0|1) exit 0 ;; esac\n'
    )
    (directory / "toggle").chmod(0o755)
    r = sh(f"{PRELUDE}plugin_validate partial", env=toggles)
    assert "未覆盖插件依赖：needed" in r.out + r.err, r


def test_validate_accepts_reordered_alternative_requires(sh, toggles, box: Sandbox):
    directory = box.root / "plugins" / "alt"
    directory.mkdir()
    (directory / "plugin.conf").write_text("id=alt\nname=Alt\nrequires=a|b\nbin=impl\n")
    (directory / "impl").write_text("#!/bin/sh\nexit 0\n")
    (directory / "impl").chmod(0o755)
    (directory / "toggle").write_text(
        '#!/bin/sh\ncase "${1:-}" in requires) echo "b|a" ;; 0|1) exit 0 ;; esac\n'
    )
    (directory / "toggle").chmod(0o755)
    sh(f"{PRELUDE}plugin_validate alt", env=toggles).assert_rc(0)
