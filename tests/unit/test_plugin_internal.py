"""插件引擎内部：扫描字段、第一方判定、依赖、槽位、校验、alias 反查。

从 CLI 触达不到（或只有一半），所以走 sh() 调 lib/plugin/* 的函数。
"""

from __future__ import annotations

from support.omakase import Sandbox

PRELUDE = (
    'source "$OMAKASE_HOME/lib/plugin/cli.sh"\n'
    "import plugin/query plugin/validate plugin/run "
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


def test_scan_prefers_enabled_user_override_and_marks_third_party(sh, box: Sandbox):
    repo = box.root / "r"
    user = box.root / "u"
    plugin_dir(repo, "same")
    plugin_dir(user, "same")
    plugin_dir(user, "third")
    conf = box.root / "plugins.conf"
    conf.write_text("enabled=same\n")
    env = {**scan_env(repo, user), "PLUGINS_CONF": str(conf)}
    r = sh(f"{PRELUDE}plugin_scan_dirs", env=env).assert_rc(0)
    rows = {line.split("\t")[0]: line.split("\t") for line in r.out_lines}
    assert rows["same"][1] == str(user / "same"), rows["same"]
    assert rows["same"][2] == "0", "启用的用户覆盖按第三方处理"
    assert rows["third"][2] == "0"


def test_scan_disabled_user_override_falls_back_to_bundled(sh, box: Sandbox):
    repo = box.root / "r"
    user = box.root / "u"
    plugin_dir(repo, "same")
    plugin_dir(user, "same")
    r = sh(f"{PRELUDE}plugin_scan_dirs", env=scan_env(repo, user)).assert_rc(0)
    rows = {line.split("\t")[0]: line.split("\t") for line in r.out_lines}
    assert rows["same"][1] == str(repo / "same"), rows["same"]
    assert rows["same"][2] == "1", rows["same"]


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


def test_alias_reserved_allows_about(sh):
    r = sh(
        f"{PRELUDE}plugin_alias_reserved about || printf 'allowed;'; plugin_alias_reserved ui-theme && printf 'reserved;'; plugin_alias_reserved doctor && printf 'doctor-reserved'"
    )
    assert r.out == "allowed;reserved;doctor-reserved", r.out


def test_alias_exec_refuses_when_plugin_disabled(sh, box: Sandbox):
    # 第三方插件才需要先启用；第一方随仓库分发，随时可跑
    user = box.root / "u"
    plugin_dir(user, "notifyplug", conf="id=notifyplug\nname=notifyplug\nalias=notify\nbin=impl\n")
    env = scan_env(box.root / "r", user)
    env["PLUGINS_CONF"] = str(box.root / "plugins.conf")
    r = sh(f"{PRELUDE}plugin_alias_exec notify hello", env=env)
    assert r.rc != 0, "未启用的插件不该接管命令"
    assert r.out.strip() == "", "接管失败时也不该回退内置"
    owner = sh(f"{PRELUDE}plugin_alias_owner notify", env=env)
    assert owner.rc != 0 and owner.out == "", "未启用的插件不该出现在 alias owner 里"


def test_alias_owner_skips_blocked_plugin(sh, box: Sandbox):
    repo = box.root / "r"
    plugin_dir(
        repo,
        "blocked",
        conf="id=blocked\nalias=about\nrequires=definitely_not_a_command\nbin=impl\n",
    )
    r = sh(f"{PRELUDE}plugin_alias_owner about", env=scan_env(repo, box.root / "u"))
    assert r.rc != 0 and r.out == "", r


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


def test_depends_blocks_until_dependency_enabled(sh, box: Sandbox):
    repo = box.root / "r"
    user = box.root / "u"
    plugin_dir(repo, "app", conf="id=app\nname=app\ndepends=dep\nbin=impl\n")
    plugin_dir(user, "dep", conf="id=dep\nname=dep\nbin=impl\n")
    env = scan_env(repo, user)
    env["PLUGINS_CONF"] = str(box.config / "omakase" / "plugins.conf")
    code = f"""{PRELUDE}
plugin_find app
plugin_field requires; req="$_PLUGIN_FIELD"
plugin_field depends; dep="$_PLUGIN_FIELD"
plugin_state app 1 "$req" "$dep"
printf '%s|%s\\n' "$_PLUGIN_STATE" "$_PLUGIN_DEPENDS_MISSING"
plugin_enabled_save dep
plugin_find app
plugin_field requires; req="$_PLUGIN_FIELD"
plugin_field depends; dep="$_PLUGIN_FIELD"
plugin_state app 1 "$req" "$dep"
printf '%s|%s\\n' "$_PLUGIN_STATE" "$_PLUGIN_DEPENDS_MISSING"
"""
    r = sh(code, env=env).assert_rc(0)
    assert r.out_lines == ["blocked|dep", "bundled|"], r.out_lines


def test_depends_cycle_is_blocked_and_validate_rejects(sh, box: Sandbox):
    repo = box.root / "r"
    user = box.root / "u"
    plugin_dir(repo, "a", conf="id=a\nname=a\ndepends=b\nbin=impl\n")
    plugin_dir(repo, "b", conf="id=b\nname=b\ndepends=a\nbin=impl\n")
    env = scan_env(repo, user)
    code = f"""{PRELUDE}
plugin_find a
plugin_field depends
if plugin_depends_missing "$_PLUGIN_FIELD"; then printf 'ok'; else printf 'blocked:%s' "$_PLUGIN_DEPENDS_MISSING"; fi
"""
    r = sh(code, env=env).assert_rc(0)
    assert r.out == "blocked:b", r.out
    v = sh(f"{PRELUDE}plugin_validate a", env=env)
    assert v.rc != 0 and "循环依赖" in v.out, v


def test_validate_rejects_bad_depends_tokens(sh, box: Sandbox):
    repo = box.root / "r"
    user = box.root / "u"
    plugin_dir(repo, "badid", conf="id=badid\nname=badid\ndepends=bad/id\nbin=impl\n")
    plugin_dir(repo, "self", conf="id=self\nname=self\ndepends=self\nbin=impl\n")
    env = scan_env(repo, user)
    assert "非法插件 id" in sh(f"{PRELUDE}plugin_validate badid", env=env).out
    out = sh(f"{PRELUDE}plugin_validate self", env=env).out
    assert out.count("不能依赖自己") == 1, out
    assert "循环依赖" not in out, out


def test_alias_owner_skips_depends_blocked_plugin(sh, box: Sandbox):
    repo = box.root / "r"
    plugin_dir(
        repo,
        "needs",
        conf="id=needs\nname=needs\nalias=about\ndepends=nope\nbin=impl\n",
    )
    r = sh(f"{PRELUDE}plugin_alias_owner about", env=scan_env(repo, box.root / "u"))
    assert r.rc != 0 and r.out == "", r


def test_scan_ignores_empty_user_conf(sh, box: Sandbox):
    repo = box.root / "r"
    user = box.root / "u"
    plugin_dir(repo, "good")
    (user / "empty").mkdir(parents=True)
    (user / "empty" / "plugin.conf").write_text("")
    r = sh(f"{PRELUDE}plugin_scan_dirs", env=scan_env(repo, user)).assert_rc(0)
    rows = [line.split("\t") for line in r.out_lines]
    assert [(row[0], row[2]) for row in rows] == [("good", "1")], rows


def test_meta_parse_reads_last_line_without_newline(sh, box: Sandbox):
    repo = box.root / "r"
    plugin_dir(repo, "nl", conf="id=nl\nname=nl\nrequires=definitely_missing")
    code = f"{PRELUDE}_plugin_meta_load nl && printf '%s' \"${{_PLUGIN_META_REQUIRES[nl]}}\""
    r = sh(code, env=scan_env(repo, box.root / "u")).assert_rc(0)
    assert r.out == "definitely_missing", r.out


def test_blocked_plugins_omitted_from_active_and_merged_dirs(sh, box: Sandbox):
    repo = box.root / "r"
    user = box.root / "u"
    plugin_dir(repo, "ok")
    plugin_dir(repo, "base", conf="id=base\nname=base\nrequires=definitely_missing\nbin=impl\n")
    plugin_dir(user, "third", conf="id=third\nname=third\nrequires=definitely_missing\nbin=impl\n")
    plugin_dir(user, "good")
    conf = box.config / "omakase" / "plugins.conf"
    conf.parent.mkdir(parents=True, exist_ok=True)
    conf.write_text("enabled=third good\n")
    env = {**scan_env(repo, user), "PLUGINS_CONF": str(conf)}
    code = f"""{PRELUDE}
plugin_active_dirs
printf '%s\\n' --
plugin_merged_dirs
"""
    r = sh(code, env=env).assert_rc(0)
    active, merged = r.out.split("--\n", 1)
    assert [line.split("\t")[0] for line in active.splitlines()] == ["ok", "good"], r.out
    assert [line.split("\t")[0] for line in merged.splitlines()] == ["good"], r.out


def test_validate_rejects_reserved_alias(sh, box: Sandbox):
    repo = box.root / "r"
    plugin_dir(repo, "resv", conf="id=resv\nname=resv\nalias=ui-theme\nbin=impl\n")
    r = sh(f"{PRELUDE}plugin_validate resv", env=scan_env(repo, box.root / "u"))
    assert "保留命令" in r.out, r


def test_plugin_meta_cache_reloads_after_enabling_user_override(sh, box: Sandbox):
    repo = box.root / "r"
    user = box.root / "u"
    plugin_dir(repo, "same", conf="id=same\nname=same\nrequires=definitely_missing\nbin=impl\n")
    plugin_dir(user, "same", conf="id=same\nname=user\nbin=impl\n")
    conf = box.root / "plugins.conf"
    env = {**scan_env(repo, user), "PLUGINS_CONF": str(conf)}
    code = f"""{PRELUDE}
plugin_available same && printf ok || printf blocked
plugin_enabled_save same
printf '|'
plugin_available same && printf ok || printf blocked
"""
    r = sh(code, env=env).assert_rc(0)
    assert r.out == "blocked|ok", r.out


def test_raw_meta_load_does_not_poison_effective_cache(sh, box: Sandbox):
    repo = box.root / "r"
    user = box.root / "u"
    plugin_dir(repo, "same", conf="id=same\nname=same\nrequires=repo_dep\nbin=impl\n")
    plugin_dir(user, "same", conf="id=same\nname=user\nrequires=user_dep\nbin=impl\n")
    env = scan_env(repo, user)
    code = f"""{PRELUDE}
_plugin_meta_load same && printf '%s|' "${{_PLUGIN_META_REQUIRES[same]}}"
_plugin_meta_load same 1 && printf '%s|' "${{_PLUGIN_META_REQUIRES[same]}}"
_plugin_meta_load same && printf '%s' "${{_PLUGIN_META_REQUIRES[same]}}"
"""
    r = sh(code, env=env).assert_rc(0)
    assert r.out == "repo_dep|user_dep|repo_dep", r.out


def test_bundled_user_override_keeps_first_party_and_adds_own_static_dirs(sh, box: Sandbox):
    repo = box.root / "r"
    user = box.root / "u"
    plugin_dir(repo, "same", files={"render.conf": "app|t.tpl|out||\n"})
    plugin_dir(user, "same", files={"render.conf": "app|u.tpl|uout||\n"})
    conf = box.root / "plugins.conf"
    conf.write_text("enabled=same\n")
    env = {**scan_env(repo, user), "PLUGINS_CONF": str(conf)}
    active = sh(f"{PRELUDE}\nplugin_active_dirs", env=env).assert_rc(0)
    merged = sh(f"{PRELUDE}\nplugin_merged_dirs", env=env).assert_rc(0)
    assert str(repo / "same") in active.out and str(user / "same") in active.out, active.out
    assert f"same\t{user / 'same'}" in merged.out_lines, merged.out
