"""渲染与主题的内部语义：目标枚举、用户层优先、签名、失败即无产物。

这些从 CLI 只能看到结果，看不到「声明了什么」「签名怎么算」，所以走 sh()。
"""

from __future__ import annotations

import shutil

from support.omakase import REPO_ROOT, Sandbox

PRELUDE = "import theme/engine\n"


def prepare(box: Sandbox, *, user: bool = False) -> dict[str, str]:
    """仓库主题复制进沙盒：测试会往里加模板/主题，不能污染仓库。"""
    themes = box.home / "themes"
    shutil.copytree(REPO_ROOT / "themes", themes)
    env = {
        "OMAKASE_THEMES_DIR": str(themes),
        "THEMES_USER_DIR": str(box.home / "user-themes"),
    }
    if user:
        (box.home / "user-themes").mkdir(parents=True)
        (box.home / "user-themes" / "templates").mkdir(parents=True)
    return env


def test_targets_include_plugin_declarations(sh, box: Sandbox):
    env = prepare(box)
    r = sh(f"{PRELUDE}theme_render_targets", env=env).assert_rc(0)
    for name in (
        "plugins/launcher/launcher.rasi.tpl",
        "plugins/powermenu/powermenu.rasi.tpl",
        "plugins/calendar/calendar.rasi.tpl",
        "plugins/theme-templates/templates/rofi.rasi.tpl",
    ):
        assert name in r.out, name


def test_menu_conf_does_not_list_plugin_products(sh, box: Sandbox):
    env = prepare(box)
    r = sh('printf "%s" "$(cat "$MENU_RENDER_CONF")"', env=env).assert_rc(0)
    assert "plugins/launcher/launcher.rasi.tpl" not in r.out


def test_theme_dir_precedence(sh, box: Sandbox):
    env = prepare(box, user=True)
    user = box.home / "user-themes"
    shutil.copytree(REPO_ROOT / "themes" / "nord", user / "nord")
    code = f"""{PRELUDE}
theme_dir nord; printf '%s|' "$REPLY"
theme_dir gruvbox; printf '%s' "$REPLY"
"""
    r = sh(code, env=env).assert_rc(0)
    repo = box.home / "themes"
    assert r.out == f"{user / 'nord'}|{repo / 'gruvbox'}", r.out


def test_theme_dir_rejects_traversal(sh, box: Sandbox):
    sh(f"{PRELUDE}theme_dir ../etc", env=prepare(box)).assert_rc(1)


def test_theme_preview_falls_back_to_repo(sh, box: Sandbox):
    env = prepare(box, user=True)
    user = box.home / "user-themes"
    # 只覆盖调色板、不带预览图：这样才验证「回落到仓库同名主题的预览」
    (user / "nord").mkdir(parents=True)
    shutil.copy(REPO_ROOT / "themes" / "nord" / "colors.toml", user / "nord")
    code = f"""{PRELUDE}
theme_preview nord; printf '%s|' "$REPLY"
theme_preview nosuch; printf '%s' "$REPLY"
"""
    r = sh(code, env=env).assert_rc(0)
    # 用户目录那份没有预览图时会回落到仓库同名主题
    repo_nord = box.home / "themes" / "nord"
    assert r.out == f"{repo_nord / 'preview.jpg'}|", r.out


def test_user_template_wins(sh, box: Sandbox):
    env = prepare(box, user=True)
    user = box.home / "user-themes"
    (user / "templates" / "rofi").mkdir(parents=True)
    mine = user / "templates" / "rofi" / "viewer.rasi.tpl"
    mine.write_text("user-template {{ background }}\n")
    r = sh(f"{PRELUDE}theme_render_targets", env=env).assert_rc(0)
    repo = REPO_ROOT / "menu" / "templates"
    assert f"rofi|{mine}|rofi/omakase-viewer.rasi||" in r.out
    assert f"rofi|{repo / 'rofi' / 'menu.rasi.tpl'}|rofi/omakase-menu.rasi||" in r.out


def test_render_declaration_rejects_escaping_template(sh, box: Sandbox):
    env = prepare(box)
    conf = box.home / "bad-render.conf"
    conf.write_text("app|../outside.tpl|out.conf||\n")
    env["MENU_RENDER_CONF"] = str(conf)
    r = sh(f"{PRELUDE}theme_render_targets", env=env).assert_rc(1)
    assert "相对路径" in r.err, r


def test_missing_key_fails_without_output(sh, box: Sandbox):
    env = prepare(box)
    themes = box.home / "themes"
    broken = box.home / "broken.toml"
    text = (themes / "nord" / "colors.toml").read_text()
    broken.write_text(
        "".join(line for line in text.splitlines(True) if not line.startswith("cyan"))
    )
    out = box.home / "broken.rasi"
    code = f"""{PRELUDE}
theme_render_file "{broken}" "$OMAKASE_HOME/plugins/theme-templates/templates/rofi.rasi.tpl" "{out}"
"""
    sh(code, env=env).assert_rc(1)
    assert not out.exists()


def test_state_dir_failure_is_reported(sh, box: Sandbox):
    env = prepare(box)
    blocker = box.home / "state-block"
    blocker.write_text("not a dir")
    env["XDG_STATE_HOME"] = str(blocker)
    r = sh(f"{PRELUDE}theme_render_outputs nord", env=env).assert_rc(1)
    assert "状态目录" in r.err, r


def signature(sh, box: Sandbox, env: dict[str, str], theme: str = "") -> str:
    code = f'{PRELUDE}theme_render_signature {theme}\nprintf "%s" "$REPLY"'.strip()
    return sh(code, env=env).assert_rc(0).out


def test_signature_tracks_user_theme_template_and_font(sh, box: Sandbox):
    env = prepare(box, user=True)
    user = box.home / "user-themes"
    shutil.copytree(REPO_ROOT / "themes" / "nord", user / "mine")

    before = signature(sh, box, env)
    with (user / "mine" / "colors.toml").open("a") as fh:
        fh.write("\n# tweak\n")
    assert signature(sh, box, env) != before, "改用户主题后签名该变"

    before = signature(sh, box, env)
    (user / "templates" / "rofi").mkdir(parents=True)
    (user / "templates" / "rofi" / "viewer.rasi.tpl").write_text("v2\n")
    assert signature(sh, box, env) != before, "改用户模板后签名该变"

    before = signature(sh, box, env)
    box.write_conf("ui_font_size=13\n")
    assert signature(sh, box, env) != before, "改字体后签名该变"

    before = signature(sh, box, env)
    box.write_conf("ui_font_size=13\nvolume_step=7\n")
    assert signature(sh, box, env) == before, "与渲染无关的键不该影响签名"


def test_signature_rejects_missing_theme(sh, box: Sandbox):
    env = prepare(box)
    sh(f"{PRELUDE}theme_render_signature no-such-theme", env=env).assert_rc(1)


def test_signature_rejects_missing_template(sh, box: Sandbox):
    env = prepare(box)
    (box.root / "bad-render.conf").write_text("app|missing.tpl|out.conf||\n")
    env["MENU_RENDER_CONF"] = str(box.root / "bad-render.conf")
    sh(f"{PRELUDE}theme_render_signature nord", env=env).assert_rc(1)


def test_signature_can_be_scoped_to_one_theme(sh, box: Sandbox):
    env = prepare(box, user=True)
    user = box.home / "user-themes"
    shutil.copytree(REPO_ROOT / "themes" / "nord", user / "nord")
    shutil.copytree(REPO_ROOT / "themes" / "nord", user / "mine")

    nord = signature(sh, box, env, "nord")
    with (user / "mine" / "colors.toml").open("a") as fh:
        fh.write("\n# touch\n")
    assert signature(sh, box, env, "nord") == nord, "别的主题不该影响当前主题的签名"

    with (user / "nord" / "colors.toml").open("a") as fh:
        fh.write("\n# touch\n")
    assert signature(sh, box, env, "nord") != nord, "该主题自身的改动要算进去"


def test_signature_tracks_active_plugin_template(sh, box: Sandbox):
    env = prepare(box)
    repo = box.home / "plugins-repo"
    user = box.home / "plugins-user"
    user.mkdir()
    plugin = repo / "p"
    plugin.mkdir(parents=True)
    (plugin / "plugin.conf").write_text("id=p\nname=P\nbin=impl\n")
    (plugin / "impl").write_text("#!/usr/bin/env bash\nexit 0\n")
    (plugin / "impl").chmod(0o755)
    (plugin / "render.conf").write_text("app|tpl.tpl|out.conf||\n")
    (plugin / "tpl.tpl").write_text("color = {{ background }}\n")
    env.update(
        {
            "PLUGINS_REPO_DIR": str(repo),
            "PLUGINS_USER_DIR": str(user),
            "OMAKASE_PLUGIN_REPO_DIR": str(repo),
            "OMAKASE_PLUGIN_USER_DIR": str(user),
        }
    )
    before = signature(sh, box, env)
    (plugin / "tpl.tpl").write_text("color = {{ foreground }}\n")
    after = signature(sh, box, env)
    assert after != before
    r = sh(f"{PRELUDE}theme_render_targets", env=env).assert_rc(0)
    assert f"app|{plugin / 'tpl.tpl'}|out.conf||" in r.out


def test_reload_runs_in_parallel_and_reports_failures(sh):
    code = """import theme/engine
_theme_run_reloads <<'EOF'
reload	0	okapp	true
reload	0	failapp	false
reload	1	ignored	false
EOF
"""
    r = sh(code).assert_rc(1)
    assert "重载失败: failapp（false）" in r.err, r.err
    assert "okapp" not in r.err and "ignored" not in r.err, r.err


def test_render_conf_accepts_last_line_without_newline(sh, box: Sandbox):
    env = prepare(box)
    (box.home / "tpl.tpl").write_text("color = {{ background }}\n")
    conf = box.home / "one-line.conf"
    conf.write_text("myapp|tpl.tpl|myapp/out.conf||")
    env["MENU_RENDER_CONF"] = str(conf)
    r = sh(f"{PRELUDE}theme_render_targets", env=env).assert_rc(0)
    assert f"myapp|{box.home / 'tpl.tpl'}|myapp/out.conf||" in r.out_lines, r.out


def test_menu_render_conf_is_optional(sh, box: Sandbox):
    env = prepare(box)
    env["MENU_RENDER_CONF"] = str(box.root / "no-menu-render.conf")
    r = sh(f"{PRELUDE}theme_render_targets", env=env).assert_rc(0)
    assert any("plugins/launcher/launcher.rasi.tpl" in line for line in r.out_lines), r.out
