"""主题预览截图的参数校验与前置检查。

完整流程（tmux 布局 → 切分辨率 → 开 ghostty → 截图）要真桌面，属于 `env/` 层，
见 docs/todo.md；这里只锁「参数错了要说清楚」和「没配显示器就拒绝运行」。
"""

from __future__ import annotations

import pytest

SCRIPT = 'bash "$OMAKASE_HOME/themes/capture.sh"'


@pytest.mark.parametrize("argv", ["out.png", "--all"])
def test_missing_output_config_refuses_to_run(sh, argv: str):
    """仓库里的 capture.conf 故意留空 capture_output：没配就拍不到别人的显示器。"""
    r = sh(f"{SCRIPT} {argv}", env={"XOUT": ""}).assert_rc(1)
    assert "capture_output" in r.err, r


@pytest.mark.parametrize("argv", ["", "-h"])
def test_no_arguments_prints_usage(sh, argv: str):
    r = sh(f"{SCRIPT} {argv}".strip(), env={"XOUT": "DP-0"}).assert_rc(1)
    assert "用法" in r.err, r


@pytest.mark.parametrize("argv", ["--bogus", "--only"])
def test_bad_arguments_print_usage(sh, argv: str):
    r = sh(f"{SCRIPT} {argv}", env={"XOUT": "DP-0"}).assert_rc(1)
    assert "用法" in r.err or "需要主题名" in r.err, r


def test_help_is_usage_and_exits_nonzero(sh):
    """`-h` 走的是 usage()，本来就退 1（开发工具，不追求 --help=0）。"""
    r = sh(f"{SCRIPT} -h", env={"XOUT": "DP-0"}).assert_rc(1)
    assert "用法" in r.err, r
