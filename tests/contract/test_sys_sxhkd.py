"""sys-sxhkd 守护进程入口：配置发现、接管与 systemd 模式的区别、缺配置/缺依赖。"""

from __future__ import annotations

from support.omakase import Sandbox


def write_sxhkd_conf(box: Sandbox) -> tuple[str, list[str]]:
    conf = box.home / "sxhkd"
    (conf / "conf.d").mkdir(parents=True)
    (conf / "sxhkdrc").write_text("super + a\n\techo a\n")
    (conf / "conf.d" / "a.sxhkd").write_text("super + b\n\techo b\n")
    (conf / "conf.d" / "b.sxhkd").write_text("super + c\n\techo c\n")
    (conf / "z.conf").write_text("super + z\n\techo z\n")
    (conf / "a.conf").write_text("super + x\n\techo x\n")
    files = [
        str(conf / "sxhkdrc"),
        str(conf / "conf.d" / "a.sxhkd"),
        str(conf / "conf.d" / "b.sxhkd"),
        str(conf / "a.conf"),
        str(conf / "z.conf"),
    ]
    return str(conf), files


def test_daemon_execs_sxhkd_with_loaded_config_order(run, box: Sandbox, script):
    conf, files = write_sxhkd_conf(box)
    script("sxhkd", f"""printf 'sxhkd %s\\n' "$*" >> {box.calls}""")
    run("sys-sxhkd", env={"SXHKD_CONF_DIR": conf}).assert_rc(0)
    calls = [call for call in box.called() if call.startswith("sxhkd ")]
    assert calls == [f"sxhkd -c {' '.join(files)}"], box.called()


def test_daemon_without_config_fails(run, box: Sandbox, script):
    script("sxhkd", "exit 0\n")
    env = {"SXHKD_CONF_DIR": str(box.home / "missing")}
    r = run("sys-sxhkd", env=env).assert_rc(1)
    assert "没找到" in r.err, r


def test_sxhkd_available_and_doctor(sh, box: Sandbox, script):
    conf, _files = write_sxhkd_conf(box)
    missing_env = {**box.bare_env(), "SXHKD_CONF_DIR": conf}
    r = sh(
        "import sys/sxhkd\nsys_sxhkd_available || { printf '%s' \"$SXHKD_ERROR\"; exit 1; }",
        env=missing_env,
    )
    r.assert_rc(1)
    assert "sxhkd 未安装" in r.out, r
    r = sh("import sys/sxhkd\nsys_sxhkd_doctor", env=missing_env).assert_rc(0)
    assert "check\tbad\t缺少 sxhkd 命令" in r.out, r

    script("sxhkd", "exit 0\n")
    env = {"SXHKD_CONF_DIR": conf}
    sh("import sys/sxhkd\nsys_sxhkd_available", env=env).assert_rc(0)
    r = sh("import sys/sxhkd\nsys_sxhkd_doctor", env=env).assert_rc(0)
    assert "check\tok\tsxhkd：加载 5 个配置" in r.out, r
    r = sh(
        "import sys/sxhkd\nsys_sxhkd_doctor",
        env={"SXHKD_CONF_DIR": str(box.home / "missing")},
    ).assert_rc(0)
    assert "check\tbad\tsxhkd：" in r.out and "没有任何配置" in r.out, r


def test_daemon_without_sxhkd_reports_missing(run, box: Sandbox):
    conf, _files = write_sxhkd_conf(box)
    r = run("sys-sxhkd", env={**box.bare_env(), "SXHKD_CONF_DIR": conf}).assert_rc(1)
    assert "sxhkd 未安装" in r.err, r


def pgrep_then_exit(script, box: Sandbox, fail_after: int = 1) -> None:
    """前 fail_after 次 pgrep 返回 0（模拟还在跑），之后返回 1（模拟已被清掉）。"""
    counter = box.home / "pgrep.count"
    script(
        "pgrep",
        f"""n=$(cat {counter} 2> /dev/null || printf 0)
n=$((n + 1))
printf '%s\\n' "$n" > {counter}
[ "$n" -le {fail_after} ] && exit 0
exit 1
""",
    )


def test_daemon_takes_over_existing_instance_outside_systemd(run, box: Sandbox, script):
    conf, _files = write_sxhkd_conf(box)
    pgrep_then_exit(script, box)
    script("sxhkd", f"""printf 'sxhkd %s\\n' "$*" >> {box.calls}""")
    run("sys-sxhkd", env={"SXHKD_CONF_DIR": conf}).assert_rc(0)
    calls = box.called()
    assert "pkill -x sxhkd" in calls and "pkill -9 -x sxhkd" not in calls, calls
    assert any(call.startswith("sxhkd -c ") for call in calls), calls


def test_daemon_systemd_mode_does_not_kill_other_instance(run, box: Sandbox, script):
    conf, _files = write_sxhkd_conf(box)
    script("pgrep", "exit 0\n")
    script("sxhkd", f"""printf 'sxhkd %s\\n' "$*" >> {box.calls}""")
    env = {"SXHKD_CONF_DIR": conf, "INVOCATION_ID": "1"}
    r = run("sys-sxhkd", env=env).assert_rc(0)
    assert not any(call.startswith("pkill") for call in box.called()), box.called()
    assert "另有 sxhkd 实例在跑" in r.err, r


def test_daemon_replace_flag_kills_even_in_systemd(run, box: Sandbox, script):
    conf, _files = write_sxhkd_conf(box)
    pgrep_then_exit(script, box)
    script("sxhkd", f"""printf 'sxhkd %s\\n' "$*" >> {box.calls}""")
    env = {"SXHKD_CONF_DIR": conf, "INVOCATION_ID": "1"}
    run("sys-sxhkd", "--replace", env=env).assert_rc(0)
    assert "pkill -x sxhkd" in box.called(), box.called()


def test_restart_restarts_systemd_unit(run, box: Sandbox, script):
    script("systemctl", f"""printf 'systemctl %s\\n' "$*" >> {box.calls}""")
    run("sys-sxhkd", "--restart").assert_rc(0)
    assert "systemctl --user restart omakase-sxhkd.service" in box.called(), box.called()
