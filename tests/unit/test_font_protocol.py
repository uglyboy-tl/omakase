"""lib/sys/font.sh：fontconfig 工具探测、列表与匹配。"""

from __future__ import annotations

from support.omakase import Sandbox

PRELUDE = "import sys/font\n"


def test_font_available_and_doctor(sh, box: Sandbox, script):
    env = box.bare_env("fc-list", "fc-match", "fc-cache")
    r = sh(PRELUDE + "sys_font_available", env=env).assert_rc(1)
    r = sh(PRELUDE + "sys_font_doctor", env=env).assert_rc(0)
    assert "check\tbad\t缺少 fc-list" in r.out, r
    for cmd in ("fc-list", "fc-match", "fc-cache"):
        script(cmd, "exit 0\n")
    sh(PRELUDE + "sys_font_available", env=env).assert_rc(0)
    r = sh(PRELUDE + "sys_font_doctor", env=env).assert_rc(0)
    assert "check\tok\tfontconfig 工具可用" in r.out, r


def test_font_list_and_installed(sh, box: Sandbox, script):
    script(
        "fc-list",
        """case "$*" in
  *spacing*) printf 'Mono A\t100\nSans B\t0\n' ;;
  *) printf 'Mono A\nSans B\n' ;;
esac
""",
    )
    r = sh(PRELUDE + "sys_font_list terminal", env=box.bare_env()).assert_rc(0)
    assert r.out_lines == ["Mono A"], r
    r = sh(PRELUDE + "sys_font_list interface", env=box.bare_env()).assert_rc(0)
    assert r.out_lines == ["Sans B"], r
    sh(PRELUDE + "sys_font_installed 'Mono A'", env=box.bare_env()).assert_rc(0)
    sh(PRELUDE + "sys_font_installed 'Nope'", env=box.bare_env()).assert_rc(1)


def test_font_list_uses_spacing_and_outline(sh, box: Sandbox, script):
    script(
        "fc-list",
        """printf 'Serif\t\tTrue\tFalse\\nBitmap\t0\tFalse\tFalse\\nMono\t100\tTrue\tFalse\\nMaple Custom\t90\tTrue\tFalse\\nNoto Mono\t\tTrue\tFalse\\nEmoji\t0\tTrue\tTrue\\n'""",
    )
    r = sh(PRELUDE + "sys_font_list interface", env=box.bare_env()).assert_rc(0)
    assert r.out_lines == ["Serif"], r
    r = sh(PRELUDE + "sys_font_list terminal", env=box.bare_env()).assert_rc(0)
    assert r.out_lines == ["Maple Custom", "Mono", "Noto Mono"], r
