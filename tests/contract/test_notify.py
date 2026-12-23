"""通知与指示条：客户端探测、终端回落、--osd 取值。

notify 的约定是「一定送达」：桌面发不出去就打终端，所以两个分支都要测。
客户端按 notify-send -> dunstify 顺序探测；都没有时桌面通知能力失效。
"""

from __future__ import annotations

import pytest

from support.omakase import Sandbox

NO_SESSION = {"DISPLAY": "", "WAYLAND_DISPLAY": ""}


def test_desktop_backend_gets_urgency_and_title(run, box: Sandbox, stub):
    stub("notify-send")
    run("notify", "正文", env={"DISPLAY": ":0"}).assert_rc(0)
    assert box.called() == ["notify-send -u normal 设置 正文"], box.called()


def test_backend_lists_notify_choices(run, box: Sandbox):
    r = run("sys-backend", "--list", "notify").assert_rc(0)
    assert r.out_lines == ["auto（当前：notify-send）", "notify-send", "dunstify"], r


def test_configured_notify_backend_is_used(run, box: Sandbox, stub):
    box.write_conf("notify_backend=dunstify\n")
    stub("notify-send")
    stub("dunstify")
    run("notify", "正文", env={"DISPLAY": ":0"}).assert_rc(0)
    assert box.called() == ["dunstify -u normal 设置 正文"], box.called()


def test_dunstify_is_fallback_when_notify_send_missing(run, box: Sandbox, stub):
    stub("dunstify")
    env = {**box.bare_env("notify-send"), "DISPLAY": ":0"}
    run("notify", "正文", env=env).assert_rc(0)
    assert box.called() == ["dunstify -u normal 设置 正文"], box.called()


def test_falls_back_to_stdout_without_session(run, box: Sandbox, stub):
    stub("notify-send")
    r = run("notify", "终端正文", env=NO_SESSION).assert_rc(0)
    assert r.out.strip() == "终端正文"
    assert box.called() == [], "没有会话时不该调 notify-send"


def test_error_goes_to_stderr_without_session(run, box: Sandbox, stub):
    stub("notify-send")
    r = run("notify", "-e", "终端错误", env=NO_SESSION).assert_rc(0)
    assert r.err.strip() == "终端错误"
    assert r.out == ""


def test_backend_failure_falls_back_to_stdout(run, stub):
    stub("notify-send", exit_code=1)
    r = run("notify", "后端失败回落", env={"DISPLAY": ":0"}).assert_rc(0)
    assert r.out.strip() == "后端失败回落"


def test_no_client_falls_back_to_stdout(run, box: Sandbox):
    env = {**box.bare_env("notify-send", "dunstify"), "DISPLAY": ":0"}
    r = run("notify", "无客户端回落", env=env).assert_rc(0)
    assert r.out.strip() == "无客户端回落"


def test_multiple_words_join_into_one_line(run, stub):
    stub("notify-send")
    r = run("notify", "第一行", "第二行", env=NO_SESSION).assert_rc(0)
    assert r.out.strip() == "第一行 第二行"


@pytest.mark.parametrize("argv", [("notify",), ("notify", "-e"), ("notify", "--osd")])
def test_missing_text_is_usage_error(run, argv: tuple[str, ...]):
    r = run(*argv).assert_rc(1)
    assert "文本" in r.err or "文本" in r.out, r


@pytest.mark.parametrize("value", ["150", "101", "abc"])
def test_osd_rejects_out_of_range(run, box: Sandbox, stub, value: str):
    stub("notify-send")
    r = run("notify", "--osd", value, "超范围", env={"DISPLAY": ":0"}).assert_rc(1)
    assert "0-100" in r.err
    assert box.called() == [], "取值非法时不该发出任何东西"


def test_osd_negative_value_is_rejected(run):
    """-1 被当成未知选项而不是值，但结论一样：非法就不发。"""
    r = run("notify", "--osd", "-1", "负值").assert_rc(1)
    assert r.err.strip(), r


def test_osd_uses_notify_send_with_replace_id_and_value(run, box: Sandbox, stub):
    stub("notify-send")
    run("notify", "--osd", "30", "音量", env={"DISPLAY": ":0"}).assert_rc(0)
    assert box.called() == ["notify-send -r 2593 -t 1500 音量 -h int:value:30"], box.called()


def test_osd_dunstify_fallback_when_notify_send_missing(run, box: Sandbox, stub):
    stub("dunstify")
    env = {**box.bare_env("notify-send"), "DISPLAY": ":0"}
    run("notify", "--osd", "40", "亮度", env=env).assert_rc(0)
    assert box.called() == ["dunstify -r 2593 -t 1500 亮度 -h int:value:40"], box.called()


def test_osd_fails_without_client(run, box: Sandbox):
    env = {**box.bare_env("notify-send", "dunstify"), "DISPLAY": ":0"}
    r = run("notify", "--osd", "30", "音量", env=env).assert_rc(1)
    assert "后端都没法用" in r.err, r
    assert box.called() == []


def test_extra_positional_words_are_kept(run, box: Sandbox, stub):
    """多写几个词不该报错：`notify --osd 42 音量 多余` 照样发出去。"""
    stub("notify-send")
    run("notify", "--osd", "42", "音量", "多余", env={"DISPLAY": ":0"}).assert_rc(0)
    assert "音量 多余" in " ".join(box.called()), box.called()
