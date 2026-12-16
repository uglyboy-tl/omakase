"""doctor 的主题段：用户主题缺键要点名、同名覆盖要计数、preview 缺失要标出来。

doctor_themes 只有 doctor 用，没有 CLI 入口，走 sh()。
"""

from __future__ import annotations

import shutil

from support.omakase import REPO_ROOT, Sandbox

PRELUDE = 'source "$OMAKASE_HOME/themes/render.sh"\nimport doctor/cli\n'
PALETTE = REPO_ROOT / "themes" / "colors" / "nord" / "colors.toml"


def prepare(box: Sandbox) -> dict[str, str]:
    themes = box.home / "themes"
    shutil.copytree(REPO_ROOT / "themes", themes)
    user = box.home / "user-themes"
    (user / "colors").mkdir(parents=True)
    return {
        "OMAKASE_THEMES_DIR": str(themes),
        "RENDER_CONF_FILE": str(themes / "render.conf"),
        "THEMES_USER_DIR": str(user),
    }


def test_reports_override_count_and_missing_keys(sh, box: Sandbox):
    env = prepare(box)
    user = box.home / "user-themes"
    palette = "".join(
        line
        for line in PALETTE.read_text().splitlines(True)
        if not line.startswith(("cyan", "mode"))
    )
    (user / "colors" / "nord").mkdir()
    (user / "colors" / "nord" / "colors.toml").write_text(palette)
    (user / "colors" / "broken").mkdir()
    (user / "colors" / "broken" / "colors.toml").write_text(palette)
    # 用户目录只有一份同名拆解，两份都是 broken，所以覆盖计数是 2
    r = sh(f"{PRELUDE}doctor_themes", env=env).assert_rc(0)
    assert "同名覆盖" in r.out, r
    assert "缺键：cyan" in r.out, r
    assert "缺键：mode" not in r.out, "只有调色板自己用的 mode 不算缺键"
    assert "用户（无 preview.jpg）" in r.out, r
