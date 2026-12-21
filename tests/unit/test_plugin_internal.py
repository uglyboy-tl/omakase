"""插件引擎内部：扫描字段、第一方判定、依赖、槽位、校验、alias 反查。

从 CLI 触达不到（或只有一半），所以走 sh() 调 lib/plugin/* 的函数。
"""

from __future__ import annotations

from support.omakase import Sandbox

PRELUDE = (
    'source "$OMAKASE_HOME/lib/plugin/cli.sh"\n'
    "import plugin/query plugin/validate doctor/plugin plugin/run "
    "plugin/manage plugin/toggle plugin/alias\n"
)


def plugin_dir(root, pid: str, *, conf: str = "", files: dict[str, str] | None = None):
    directory = root / pid
    directory.mkdir(parents=True, exist_ok=True)
    text = conf or f"id={pid}\nname={pid}\nbin=impl\n"
    (directory / "plugin.conf").write_text(text)
    for name, body in (files or {}).items():
        (directory / name).write_text(body)
    impl = directory / "impl"
    if not impl.exists():
        impl.write_text("#!/usr/bin/env bash\nprintf '%s\\n' \"$*\"\n")
    impl.chmod(0o755)
    return directory


def test_scan_prefers_user_dir_and_marks_third_party(sh, box: Sandbox):
    repo = box.root / "r"
    user = box.root / "u"
    plugin_dir(repo, "same")
    plugin_dir(user, "same")
    plugin_dir(user, "third")
    r = sh(f"{PRELUDE}plugin_scan_dirs", env=scan_env(repo, user)).assert_rc(0)
    rows = {line.split("\t")[0]: line.split("\t") for line in r.out_lines}
    assert rows["same"][1] == str(user / "same"), rows["same"]
    assert rows["same"][2] == "0", "被覆盖的算第三方"
    assert rows["third"][2] == "0"


def test_field_keeps_inner_whitespace(sh, box: Sandbox):
    repo = box.root / "r"
    plugin_dir(repo, "fieldy", conf="id=fieldy\nname=字段  测试\nbin=impl\n")
    code = f"{PRELUDE}plugin_find fieldy\nplugin_field name\nprintf '%s' \"$_PLUGIN_FIELD\""
    r = sh(code, env=scan_env(repo, box.root / "u")).assert_rc(0)
    assert r.out == "字段  测试", repr(r.out)


def test_malformed_field_line_is_ignored(sh, box: Sandbox):
    repo = box.root / "r"
    plugin_dir(repo, "fieldy", conf="id=fieldy\nname=字段\n=bad\nbin=impl\n")
    code = f"{PRELUDE}plugin_find fieldy\nplugin_field name\nprintf '%s' \"$_PLUGIN_FIELD\""
    r = sh(code, env=scan_env(repo, box.root / "u")).assert_rc(0)
    assert r.out == "字段", repr(r.out)
    assert r.err == "", r.err


def test_first_party_detection(sh, box: Sandbox):
    repo = box.root / "r"
    user = box.root / "u"
    plugin_dir(repo, "alpha")
    plugin_dir(user, "gamma")
    code = f"""{PRELUDE}
plugin_find alpha; plugin_is_first_party alpha "$_PLUGIN_FIRST_PARTY" && printf 'alpha;'
plugin_find gamma; plugin_is_first_party gamma "$_PLUGIN_FIRST_PARTY" || printf 'gamma;'
"""
    r = sh(code, env=scan_env(repo, user)).assert_rc(0)
    assert r.out == "alpha;gamma;", r


def test_deps_missing_lists_whole_group(sh, box: Sandbox):
    repo = box.root / "r"
    plugin_dir(
        repo, "beta", conf="id=beta\nname=beta\nrequires=definitely_not_a_command\nbin=impl\n"
    )
    code = (
        f"{PRELUDE}\nplugin_find beta\nplugin_field requires\n"
        'plugin_deps_missing "$_PLUGIN_FIELD"\nprintf \'%s\' "$_PLUGIN_MISSING"'
    )
    r = sh(code, env=scan_env(repo, box.root / "u")).assert_rc(0)
    assert r.out == "definitely_not_a_command", r


def test_slots_are_inferred_from_directory(sh, box: Sandbox):
    repo = box.root / "r"
    plugin_dir(repo, "kbar", files={"polybar.ini": "[module/kbar]\n"})
    plugin_dir(repo, "nobind", files={"bindings.sxhkd": ""})
    plugin_dir(
        repo, "everything", conf="id=everything\nname=everything\nmenu_label=菜单\nbin=impl\n"
    )
    (repo / "everything" / "bindings.sxhkd").write_text("super + y\n\tonlys\n")
    code = f"""{PRELUDE}
slots() {{
  plugin_find "$1" || return 1
  local k=""
  [ -f "$_PLUGIN_DIR/polybar.ini" ] && k+="bar "
  [ -s "$_PLUGIN_DIR/bindings.sxhkd" ] && k+="bindings "
  plugin_field menu_label
  [ -n "$_PLUGIN_FIELD" ] && k+="menu"
  printf '%s' "${{k% }}"
}}
printf '%s|' "$(slots kbar)" "$(slots nobind)" "$(slots everything)"
"""
    r = sh(code, env=scan_env(repo, box.root / "u")).assert_rc(0)
    assert r.out == "bar||bindings menu|", r.out


def test_doctor_reports_dirs_without_id(sh, box: Sandbox):
    repo = box.root / "r"
    plugin_dir(repo, "noid", conf="name=没有 id\nbin=impl\n")
    r = sh(f"{PRELUDE}doctor_plugin_bad_dirs", env=scan_env(repo, box.root / "u")).assert_rc(0)
    assert "noid" in r.out, r


def test_doctor_reports_repo_dir_name_mismatch(sh, box: Sandbox):
    repo = box.root / "r"
    plugin_dir(repo, "wrong-dir", conf="id=right-id\nname=名字\nbin=impl\n")
    r = sh(f"{PRELUDE}doctor_plugin_bad_dirs", env=scan_env(repo, box.root / "u")).assert_rc(0)
    assert "目录名必须等于 id" in r.out, r


def test_validate_rejects_broken_defaults(sh, box: Sandbox):
    repo = box.root / "r"
    plugin_dir(repo, "badd", files={"defaults.conf": "broken line without equals\n"})
    r = sh(f"{PRELUDE}plugin_validate badd", env=scan_env(repo, box.root / "u"))
    assert "key=value" in r.out + r.err, r


def test_validate_rejects_polybar_without_module(sh, box: Sandbox):
    repo = box.root / "r"
    plugin_dir(repo, "nobar", files={"polybar.ini": "; 只有注释\n[bar/main]\n"})
    r = sh(f"{PRELUDE}plugin_validate nobar", env=scan_env(repo, box.root / "u"))
    assert "module" in r.out + r.err, r


def test_validate_rejects_reserved_prefix(sh, box: Sandbox):
    repo = box.root / "r"
    plugin_dir(repo, "omakase-evil")
    r = sh(f"{PRELUDE}plugin_validate omakase-evil", env=scan_env(repo, box.root / "u"))
    assert "保留前缀" in r.out + r.err, r


def test_validate_rejects_symlink(sh, box: Sandbox):
    repo = box.root / "r"
    directory = plugin_dir(repo, "linked")
    (directory / "link.txt").symlink_to("/etc/passwd")
    r = sh(f"{PRELUDE}plugin_validate linked", env=scan_env(repo, box.root / "u"))
    assert "符号链接" in r.out + r.err, r


def test_validate_accepts_normal_plugin(sh, box: Sandbox):
    repo = box.root / "r"
    plugin_dir(repo, "alpha")
    sh(f"{PRELUDE}plugin_validate alpha", env=scan_env(repo, box.root / "u")).assert_rc(0)


def test_alias_owner_reverse_lookup(sh, box: Sandbox):
    repo = box.root / "r"
    plugin_dir(repo, "aliasplug", conf="alias=ap\nid=aliasplug\nbin=impl\n")
    plugin_dir(repo, "orderplug", conf="alias=order cmd\nid=orderplug\nbin=impl\n")
    plugin_dir(repo, "multi", conf="id=multi\nalias=notify volume\nbin=impl\n")
    env = scan_env(repo, box.root / "u")
    code = f"""{PRELUDE}
printf '%s|' "$(plugin_alias_owner ap)" "$(plugin_alias_owner order)" \\
  "$(plugin_alias_owner cmd)" "$(plugin_alias_owner notify)" "$(plugin_alias_owner volume)"
plugin_alias_owner menu > /dev/null 2>&1 || printf 'menu-not-claimed'
"""
    r = sh(code, env=env).assert_rc(0)
    assert r.out == "aliasplug|orderplug|orderplug|multi|multi|menu-not-claimed", r.out


def test_wired_reflects_render_state(sh, box: Sandbox):
    repo = box.root / "r"
    plugin_dir(repo, "delta", files={"bindings.sxhkd": "super + y\n\tomakase plugin run delta\n"})
    env = scan_env(repo, box.root / "u")
    env["PLUGINS_SXHKD_OUT"] = str(box.config / "omakase" / "hooks" / "plugins.sxhkd")
    code = f"{PRELUDE}doctor_plugin_wired delta"
    sh(code, env=env).assert_rc(1)
    out = box.config / "omakase" / "hooks" / "plugins.sxhkd"
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text("# omakase plugin: delta\nsuper + y\n")
    sh(code, env=env).assert_rc(0)


def scan_env(repo, user) -> dict[str, str]:
    return {"PLUGINS_REPO_DIR": str(repo), "PLUGINS_USER_DIR": str(user)}


def test_bundled_means_repo_has_this_id(sh, box: Sandbox):
    repo = box.root / "r"
    user = box.root / "u"
    plugin_dir(repo, "shared")
    plugin_dir(user, "shared", conf="id=shared\nname=用户版\nbin=impl\n")
    plugin_dir(user, "gamma")
    env = scan_env(repo, user)
    code = f"""{PRELUDE}
plugin_find shared; plugin_bundled shared && printf 'shared;'
plugin_find gamma; plugin_bundled gamma || printf 'gamma;'
"""
    r = sh(code, env=env).assert_rc(0)
    assert r.out == "shared;gamma;", r


def test_alias_reserved_allows_only_ui_about(sh):
    r = sh(
        f"{PRELUDE}plugin_alias_reserved ui-about || printf 'allowed;'; plugin_alias_reserved ui-theme && printf 'reserved'"
    )
    assert r.out == "allowed;reserved", r.out


def test_alias_exec_refuses_when_plugin_disabled(sh, box: Sandbox):
    # 第三方插件才需要先启用；第一方随仓库分发，随时可跑
    user = box.root / "u"
    plugin_dir(user, "notifyplug", conf="id=notifyplug\nname=notifyplug\nalias=notify\nbin=impl\n")
    env = scan_env(box.root / "r", user)
    env["PLUGINS_CONF"] = str(box.root / "plugins.conf")
    r = sh(f"{PRELUDE}plugin_alias_exec notify hello", env=env)
    assert r.rc != 0, "未启用的插件不该接管命令"
    assert r.out.strip() == "", "接管失败时也不该回退内置"


def test_alias_owner_skips_blocked_plugin(sh, box: Sandbox):
    repo = box.root / "r"
    plugin_dir(
        repo,
        "blocked",
        conf="id=blocked\nalias=ui-about\nrequires=definitely_not_a_command\nbin=impl\n",
    )
    r = sh(f"{PRELUDE}plugin_alias_owner ui-about", env=scan_env(repo, box.root / "u"))
    assert r.rc != 0 and r.out == "", r


def test_alias_conflicts_skip_blocked_plugin(sh, box: Sandbox):
    repo = box.root / "r"
    plugin_dir(
        repo,
        "blocked",
        conf="id=blocked\nalias=notify\nrequires=definitely_not_a_command\nbin=impl\n",
    )
    plugin_dir(repo, "active", conf="id=active\nalias=notify\nbin=impl\n")
    r = sh(f"{PRELUDE}doctor_plugin_alias_conflicts", env=scan_env(repo, box.root / "u"))
    assert r.out == "", r


def test_alpha_has_no_slots(sh, box: Sandbox):
    repo = box.root / "r"
    plugin_dir(repo, "alpha")
    code = f"""{PRELUDE}
plugin_find alpha
k=""
[ -f "$_PLUGIN_DIR/polybar.ini" ] && k+="bar "
[ -s "$_PLUGIN_DIR/bindings.sxhkd" ] && k+="bindings "
plugin_field menu_label
[ -n "$_PLUGIN_FIELD" ] && k+="menu"
printf '[%s]' "${{k% }}"
"""
    r = sh(code, env=scan_env(repo, box.root / "u")).assert_rc(0)
    assert r.out == "[]", r
