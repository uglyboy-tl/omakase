"""doctor 的依赖检查纯函数。"""

from __future__ import annotations


def test_dep_present_accepts_alternatives(sh):
    code = """import doctor/deps
_deps_spec_present 'cmd:definitely_missing|bash' && printf ok
_deps_spec_present 'cmd:definitely_missing' || printf miss
"""
    r = sh(code).assert_rc(0)
    assert r.out == "okmiss", r
