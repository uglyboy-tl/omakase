"""bash 覆盖率轨迹解析：嵌套调用加前缀、路径带 ../.. 也要能归到正确文件。"""

from __future__ import annotations

from support import bash_cov


def test_trace_regex_matches_nested_call_depth():
    for line in (
        "+@/repo/lib/a.sh:12: cmd",
        "++@/repo/lib/a.sh:12: cmd",
        "+++@/repo/lib/a.sh:3: x",
    ):
        match = bash_cov.TRACE.match(line)
        assert match and match.group(1) == "/repo/lib/a.sh" and match.group(2) in {"12", "3"}


def test_trace_regex_ignores_non_trace_lines():
    assert bash_cov.TRACE.match("+ /repo/lib/a.sh:12: cmd") is None
    assert bash_cov.TRACE.match("normal output") is None
