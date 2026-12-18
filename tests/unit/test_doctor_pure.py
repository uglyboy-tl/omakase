"""doctor 的解析纯函数：polybar include 展开与模块引用检查。"""

from __future__ import annotations

from support.omakase import Sandbox

PRELUDE = "import doctor/wiring\n"


def test_polybar_include_value_strips_comment_and_space(sh):
    code = """import doctor/wiring
_polybar_include_value 'include-file = $HOME/x.ini ; 说明'
printf '|%s|' "$(_polybar_include_value 'include-file = ~/y.ini')"
_polybar_include_value 'bar/main = x' || printf 'miss'
"""
    r = sh(code).assert_rc(0)
    assert r.out == "$HOME/x.ini\n|~/y.ini|miss", r


def test_polybar_collect_and_missing_modules(sh, box: Sandbox):
    poly = box.home / "polybar"
    (poly / "modules").mkdir(parents=True)
    nested = poly / "modules" / "a.ini"
    nested.write_text("[module/a]\ntype = custom\n")
    main = poly / "config.ini"
    main.write_text(
        "include-file = ~/polybar/modules/a.ini\n"
        "[bar/main]\n"
        "modules-left = a ghost\n"
        "modules-right = b\n"
    )
    code = f"""{PRELUDE}
mapfile -t files < <(_polybar_collect_files {main})
printf 'F:%s\\n' "${{files[@]}}"
mapfile -t miss < <(_polybar_missing_modules "${{files[@]}}")
printf 'M:%s\\n' "${{miss[@]}}"
"""
    r = sh(code).assert_rc(0)
    assert f"F:{main}" in r.out, r
    assert f"F:{nested}" in r.out, r
    miss = [line[2:] for line in r.out.splitlines() if line.startswith("M:")]
    assert miss == ["b", "ghost"], miss


def test_plugin_conf_keys_scans_omakase_config_form(sh, box: Sandbox):
    defaults = box.root / "defaults.conf"
    defaults.write_text("known_key=1\n")
    repo = box.root / "plugins-repo"
    user = box.root / "plugins-user"
    user.mkdir()
    plugin = repo / "p"
    plugin.mkdir(parents=True)
    (repo / "list.conf").write_text("p\n")
    (plugin / "plugin.conf").write_text("id=p\nname=P\nbin=impl\n")
    (plugin / "impl").write_text("#!/usr/bin/env bash\nomakase config known_key missing_key\n")
    (plugin / "impl").chmod(0o755)
    env = {
        "OMAKASE_CONF_DEFAULTS_FILE": str(defaults),
        "PLUGINS_REPO_DIR": str(repo),
        "PLUGINS_USER_DIR": str(user),
        "OMAKASE_PLUGIN_REPO_DIR": str(repo),
        "OMAKASE_PLUGIN_USER_DIR": str(user),
    }
    r = sh("import doctor/plugin\ndoctor_plugin_conf_keys", env=env).assert_rc(0)
    assert "p:missing_key" in r.out, r
    assert "known_key" not in r.out, r


def test_requires_rows_and_commands_parser(sh, box: Sandbox):
    f = box.root / "requires.conf"
    f.write_text(
        "# 注释\ncore\tbad\tcmd:bash\tBash\napi/volume\tbad\tcmd:definitely_missing|bash|ls\t音量\n"
    )
    code = f"""
import requires
requires_rows {f} core
requires_check {f} api/volume
printf 'C:%s\n' "${{REQUIRES_COMMANDS[*]}}"
"""
    r = sh(code).assert_rc(0)
    assert r.out == "core\tbad\tcmd:bash\tBash\nC:bash ls\n", r


def test_dep_present_accepts_alternatives(sh):
    code = """import doctor/deps
requires_spec_present 'cmd:definitely_missing|bash' && printf ok
requires_spec_present 'cmd:definitely_missing' || printf miss
"""
    r = sh(code).assert_rc(0)
    assert r.out == "okmiss", r


def test_feature_requirements_come_from_descriptor_files(sh):
    r = sh("import doctor/deps\n_deps_descriptor_rows").assert_rc(0)
    rows = r.out.splitlines()
    assert any(row.startswith("api/volume\tbad\tcmd:wpctl|pactl|amixer\t") for row in rows), rows
    assert any(row.startswith("sys-screensaver\tbad\tlib:Xss\t") for row in rows), rows
    assert any(row.startswith("wallpaper/kde\tnote\tcmd:qdbus|qdbus6\t") for row in rows), rows


def test_wallpaper_preset_spec_lookup(sh):
    r = sh("import doctor/deps\ndeps_owner_spec wallpaper/kde").assert_rc(0)
    assert r.out.strip() == "cmd:qdbus|qdbus6", r


def test_deps_audit_detects_undeclared_and_unused_and_clean(sh, box: Sandbox):
    src = box.root / "comp.sh"
    src.write_text(
        '#!/usr/bin/env bash\nhelper() { :; }\nhelper\nmissing_tool foo\nbash -n "$1"\nawk 1\n'
    )
    rows = (
        "R\tapi/demo\tbad\tcmd:bash\tBash\n"
        "R\tapi/demo\tnote\tcmd:unused_tool\tUnused\n"
        "M\tapi/demo\tapi/demo\t" + str(src) + "\n"
    )
    r = sh(
        f"""python3 "$OMAKASE_HOME/lib/python/deps_audit.py" "$OMAKASE_HOME" <<'EOF'
{rows}EOF
"""
    ).assert_rc(0)
    assert "api/demo\tundeclared\tcmd:missing_tool" in r.out, r
    assert "cmd:helper" not in r.out, f"源文件内定义的函数调用不该算外部依赖：{r}"
    assert "cmd:awk" not in r.out, "基础系统命令不该被当成组件依赖：" + r.out
    assert "api/demo\tunused\tcmd:unused_tool" in r.out, r
    assert "api/demo\tunused\tcmd:bash" not in r.out, r


def test_requires_check_separates_required_and_optional(sh, box: Sandbox):
    f = box.root / "x.requires.conf"
    f.write_text(
        "api/x\tbad\tcmd:definitely_missing_required\t必需\n"
        "api/x\tnote\tcmd:definitely_missing_optional\t可选\n"
        "api/x\tbad\tcmd:bash\t已装\n"
    )
    code = f"""import requires
if requires_check {f} api/x; then
  printf 'status:enabled\n'
else
  printf 'status:disabled\n'
fi
printf 'M:%s\n' "$REQUIRES_MISSING"
printf 'O:%s\n' "$REQUIRES_OPTIONAL_MISSING"
"""
    r = sh(code).assert_rc(0)
    assert "M:definitely_missing_required" in r.out, r
    assert "O:definitely_missing_optional" in r.out, r
    assert "status:disabled" in r.out, r


def test_requires_validate_file_flags_bad_level_and_spec(sh, box: Sandbox):
    f = box.root / "bad.requires.conf"
    f.write_text(
        "api/x\twarn\tcmd:bash\t说明\napi/x\tbad\tnotaspec\t说明\napi/x\tbad\tcmd:bash\t\n"
        "core\tbad\tpy:dbus\tPy\n"
    )
    r = sh(f"import requires\nrequires_validate_file {f}").assert_rc(0)
    assert "级别只能是 bad 或 note" in r.out, r
    assert "检查项格式不对" in r.out, r
    assert "缺少列" in r.out, r
    assert "core 只允许 cmd:" in r.out, r


def test_requires_descriptor_path_convention(sh):
    code = """import requires
requires_descriptor_for_source "$OMAKASE_HOME/lib/api/volume.sh"
printf '%s|%s\n' "$_REQUIRES_SELF_OWNER" "${_REQUIRES_SELF_FILE##*/}"
requires_descriptor_component "$OMAKASE_HOME/lib/api/brightness.requires.conf"
requires_descriptor_for_source "$OMAKASE_HOME/lib/api/brightness.sh"
printf '%s\n' "$_REQUIRES_SELF_OWNER"
"""
    r = sh(code).assert_rc(0)
    assert r.out == "api/volume|volume.requires.conf\napi/brightness\napi/brightness\n", r


def test_deps_audit_handles_heredoc_comment_and_lib_strings(sh, box: Sandbox):
    py = box.root / "demo.py"
    py.write_text(
        '"""mentions libFake.so.1 in docs"""\nimport ctypes\nctypes.CDLL("libXss.so.1")\n'
    )
    script = box.root / "demo.sh"
    script.write_text('#!/usr/bin/env bash\n# <<EOF\necho "<<EOF"\nmissing_tool foo\n')
    rows = (
        f"R\tapi/py\tbad\tlib:Xss\tlib\n"
        f"M\tapi/py\tapi/py\t{py}\n"
        f"R\tapi/sh\tbad\tcmd:bash\tBash\n"
        f"M\tapi/sh\tapi/sh\t{script}\n"
    )
    r = sh(
        f"""python3 "$OMAKASE_HOME/lib/python/deps_audit.py" "$OMAKASE_HOME" <<'EOF'
{rows}EOF
"""
    ).assert_rc(0)
    assert "lib:Fake" not in r.out, r
    assert "api/py" not in r.out, r
    assert "api/sh\tundeclared\tcmd:missing_tool" in r.out, r


def test_deps_audit_scans_quoted_command_substitution_and_length_expansion(sh, box: Sandbox):
    script = box.root / "quoted.sh"
    script.write_text(
        '#!/usr/bin/env bash\nout="$(missing_quoted arg)"\necho ${#out} && missing_after_length\n'
    )
    rows = f"R\tapi/q\tbad\tcmd:bash\tBash\nM\tapi/q\tapi/q\t{script}\n"
    r = sh(
        f"""python3 "$OMAKASE_HOME/lib/python/deps_audit.py" "$OMAKASE_HOME" <<'EOF'
{rows}EOF
"""
    ).assert_rc(0)
    assert "api/q\tundeclared\tcmd:missing_quoted" in r.out, r
    assert "api/q\tundeclared\tcmd:missing_after_length" in r.out, r
