"""default-apps 插件：desktop 解析与 xdg-mime 调用。

rofi 交互不在自动化内；这里只测纯函数和对外部命令的调用形状。
"""

from __future__ import annotations

PRELUDE = 'source "$OMAKASE_HOME/plugins/default-apps/default-apps"\n'


def put_desktop(directory, name: str, body: str) -> None:
    directory.mkdir(parents=True, exist_ok=True)
    (directory / name).write_text(body)


def test_has_mime_matches_exact_entry(sh):
    out = sh(
        PRELUDE
        + """has_mime 'text/html;x-scheme-handler/http;' 'application/pdf x-scheme-handler/http' && printf hit
has_mime 'text/html;' 'application/pdf' || printf miss
"""
    ).assert_rc(0)
    assert out.out == "hitmiss", out


def test_scan_desktops_reads_main_section_and_user_wins(sh, box):
    user = box.home / ".local/share/applications"
    system = box.root / "share/applications"
    put_desktop(
        user,
        "browser.desktop",
        "[Desktop Entry]\nName=用户浏览器\nMimeType=text/html;x-scheme-handler/https;\n\n"
        "[Desktop Action new-window]\nName=窗口\n",
    )
    put_desktop(
        system, "browser.desktop", "[Desktop Entry]\nName=系统浏览器\nMimeType=text/html;\n"
    )
    put_desktop(system, "other.desktop", "[Desktop Entry]\nName=其它\nMimeType=application/pdf;\n")
    # 同名隐藏条目与可见条目合并；不同名隐藏条目（只有隐藏版）仍要出现
    put_desktop(
        system,
        "edge-alias.desktop",
        "[Desktop Entry]\nName=用户浏览器\nMimeType=text/html;\nNoDisplay=true\n",
    )
    put_desktop(
        system,
        "hidden-only.desktop",
        "[Desktop Entry]\nName=隐藏应用\nMimeType=application/pdf;\nNoDisplay=true\n",
    )

    out = sh(
        PRELUDE
        + """scan_desktops
printf '%s|%s|%s\\n' "${#DESKTOP_IDS[@]}" "${DESKTOP_NAME[browser.desktop]}" "${DESKTOP_IDS[1]}"
candidates_for 'text/html'
printf '%s\n' ---
candidates_for 'application/pdf'
""",
        env={
            "XDG_DATA_HOME": str(box.home / ".local/share"),
            "XDG_DATA_DIRS": str(box.root / "share"),
        },
    ).assert_rc(0)
    assert out.out.splitlines()[0] == "4|用户浏览器|edge-alias.desktop", out
    html, pdf = out.out.split("---\n")
    assert [line.split("\t") for line in html.splitlines()[1:]] == [
        ["browser.desktop", "用户浏览器"]
    ], out
    pdf_candidates = [line.split("\t") for line in pdf.splitlines()]
    assert ["hidden-only.desktop", "隐藏应用"] in pdf_candidates, out


def test_set_default_passes_each_mime_to_xdg_mime(sh, box):
    box.stub("xdg-mime")
    sh(PRELUDE + 'set_default edge.desktop "text/html x-scheme-handler/http"').assert_rc(0)
    calls = [c for c in box.called() if c.startswith("xdg-mime ")]
    assert calls == [
        "xdg-mime default edge.desktop text/html",
        "xdg-mime default edge.desktop x-scheme-handler/http",
    ], calls


def test_scan_merges_mimetypes_from_overridden_desktop(sh, box):
    user = box.home / ".local/share/applications"
    system = box.root / "share/applications"
    put_desktop(
        user,
        "vim.desktop",
        "[Desktop Entry]\nName=Vim\nExec=vim %F\nNoDisplay=true\n",
    )
    put_desktop(
        system,
        "vim.desktop",
        "[Desktop Entry]\nName=Vim\nMimeType=text/plain;text/x-csrc;\n",
    )
    out = sh(
        PRELUDE
        + """scan_desktops
printf '%s|%s\\n' "${#DESKTOP_IDS[@]}" "${DESKTOP_NAME[vim.desktop]}"
candidates_for 'text/plain'
""",
        env={
            "XDG_DATA_HOME": str(box.home / ".local/share"),
            "XDG_DATA_DIRS": str(box.root / "share"),
        },
    ).assert_rc(0)
    lines = out.out.splitlines()
    assert lines[0] == "1|Vim", out
    assert lines[1] == "vim.desktop\tVim", out


def test_scan_respects_hidden_deletion_override(sh, box):
    user = box.home / ".local/share/applications"
    system = box.root / "share/applications"
    put_desktop(user, "gone.desktop", "[Desktop Entry]\nName=已删\nHidden=true\n")
    put_desktop(system, "gone.desktop", "[Desktop Entry]\nName=已删\nMimeType=text/html;\n")
    out = sh(
        PRELUDE
        + """scan_desktops
printf '%s\\n' "${#DESKTOP_IDS[@]}"
candidates_for 'text/html'
""",
        env={
            "XDG_DATA_HOME": str(box.home / ".local/share"),
            "XDG_DATA_DIRS": str(box.root / "share"),
        },
    ).assert_rc(0)
    assert out.out.splitlines() == ["0"], out
