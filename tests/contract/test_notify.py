"""通知与指示条：后端选择、终端回落、--osd 取值。

`notify` 的约定是「一定送达」：桌面发不出去就打终端，所以两个分支都要测。
"""

from __future__ import annotations

import pytest

from support.omakase import Sandbox

NO_SESSION = {"DISPLAY": "", "WAYLAND_DISPLAY": ""}


def write_conf(box: Sandbox, text: str) -> None:
    box.write_conf(text)


def test_desktop_backend_gets_urgency_and_title(run, box: Sandbox, stub):
    stub("notify-send")
    run("notify", "正文", env={"DISPLAY": ":0"}).assert_rc(0)
    assert box.called() == ["notify-send -u normal 设置 正文"], box.called()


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


@pytest.mark.parametrize(
    "osd,dunstify,expected",
    [
        ("dunst", True, "dunstify -r 2593"),
        ("notify-send", True, "notify-send -t 1500"),
        ("none", True, None),
        # 配了 dunst 但 dunstify 跑不起来：退回 notify-send
        ("dunst", False, "notify-send -t 1500"),
    ],
)
def test_osd_backends(run, box: Sandbox, stub, osd, dunstify, expected):
    write_conf(box, f"osd={osd}\n")
    if dunstify:
        stub("dunstify")
    else:
        # autostub 默认给了一个假 dunstify；这里要验「dunstify 不在」的分支
        (box.bin / "dunstify").unlink()
    stub("pgrep")
    stub("notify-send")
    run("notify", "--osd", "30", "音量", env={"DISPLAY": ":0"}).assert_rc(0)
    call = " | ".join(box.called())
    if expected is None:
        assert box.called() == [], box.called()
        return
    assert expected in call, box.called()
    if "dunstify" in expected:
        assert "-r 2593" in call and "int:value:30" in call, box.called()


def test_osd_timeout_is_constant(run, box: Sandbox, stub):
    """指示条停留时长是观感参数，不是用户配置：1500ms 写死在 notify.sh。"""
    write_conf(box, "osd=notify-send\n")
    stub("notify-send")
    run("notify", "--osd", "40", "亮度", env={"DISPLAY": ":0"}).assert_rc(0)
    assert "-t 1500" in box.called()[0], box.called()


def test_osd_backend_names_is_the_only_list(sh):
    """doctor 拿这个清单校验配置，取值只在 notify.sh 里列一次。"""
    r = sh("import api/notify\nosd_backend_names").assert_rc(0)
    assert r.out_lines == ["dunst", "notify-send", "none"], r.out


def test_choices_lists_osd_backends(run):
    r = run("notify", "--choices").assert_rc(0)
    assert r.out_lines == ["dunst", "notify-send", "none"], r.out


def test_extra_positional_words_are_kept(run, box: Sandbox, stub):
    """多写几个词不该报错：`notify --osd 42 音量 多余` 照样发出去。"""
    stub("notify-send")
    run("notify", "--osd", "42", "音量", "多余", env={"DISPLAY": ":0"}).assert_rc(0)
    assert "音量 多余" in " ".join(box.called()), box.called()
