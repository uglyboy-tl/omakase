"""doctor 契约：默认体检只报问题项；目标探查展开因果链。"""

from __future__ import annotations

import json

from support.omakase import Sandbox


def test_json_check_schema_and_exit(run):
    r = run("doctor", "--json", timeout=40)
    assert r.rc in (0, 1), r
    data = json.loads(r.out)
    assert data["mode"] == "check"
    assert data["title"].startswith("omakase ")
    assert data["version"]
    assert data["counts"] == {
        "error": sum(1 for i in data["items"] if i["level"] == "error"),
        "warn": sum(1 for i in data["items"] if i["level"] == "warn"),
    }
    assert data["ok"] is (data["counts"]["error"] == 0)
    assert r.rc == (0 if data["ok"] else 1)
    for item in data["items"]:
        assert item["level"] in {"error", "warn"}
        assert item["id"]
        assert item["domain"]
        assert item["target"]
        assert item["message"]


def test_json_reports_bad_config_and_exit_1(run, box: Sandbox):
    box.write_conf("not_a_key=1\n")
    r = run("doctor", "--json", timeout=40).assert_rc(1)
    data = json.loads(r.out)
    assert data["ok"] is False
    bad = [i for i in data["items"] if i["level"] == "error"]
    item = next(i for i in bad if "未知 key" in i["message"])
    assert item["id"] == "config.unknown-key.not_a_key"
    assert item["hint"]
    assert data["counts"]["error"] >= 1


def test_human_only_lists_problems(run, box: Sandbox):
    box.write_conf("not_a_key=1\n")
    r = run("doctor", timeout=40).assert_rc(1)
    assert "✗" in r.out
    assert "未知 key" in r.out
    assert "→" in r.out
    assert "✓" not in r.out


def test_doctor_reports_plugin_missing_requires(run):
    r = run("doctor", "--json", timeout=40)
    data = json.loads(r.out)
    item = next(i for i in data["items"] if i["id"] == "plugin.touchpad")
    assert item["level"] == "warn"
    assert "xinput" in item["message"]
    assert "探查" in item["hint"]


def test_help_lists_json_and_not_verbose(run):
    r = run("doctor", "--help").assert_rc(0)
    assert "--json" in r.out, r
    assert "--verbose" not in r.out, r


def test_deps_and_artifacts_are_gone(run):
    for target in ("deps", "artifacts"):
        r = run("doctor", target).assert_rc(1)
        dump = r.out + r.err
        assert "不接受位置参数" in dump or "用法" in dump, r


def test_explain_capability_chain_when_nothing_available(run):
    r = run("doctor", "volume", "--json", timeout=40).assert_rc(1)
    data = json.loads(r.out)
    assert data["mode"] == "explain"
    assert data["target"] == "volume"
    assert data["ok"] is False
    messages = " ".join(s["message"] for s in data["steps"])
    assert "volume_backend=auto" in messages
    assert "音量后端 当前不可用" in messages
    for backend in ("wpctl", "pactl", "amixer"):
        assert f"音量后端 {backend}" in messages
    assert any(s["level"] == "error" for s in data["steps"])


def test_explain_capability_ok_when_available(run):
    r = run("doctor", "notify", "--json", timeout=40, env={"DISPLAY": ":0"}).assert_rc(0)
    data = json.loads(r.out)
    assert data["ok"] is True
    assert any("通知客户端 notify-send 可用" in s["message"] for s in data["steps"])


def test_explain_plugin_steps(run):
    r = run("doctor", "plugin", "theme-templates", "--json", timeout=40)
    data = json.loads(r.out)
    assert data["mode"] == "explain"
    assert data["target"] == "plugin theme-templates"
    messages = " ".join(s["message"] for s in data["steps"])
    assert "声明校验通过" in messages


def test_explain_plugin_missing_dependency(run):
    r = run("doctor", "plugin", "touchpad", "--json", timeout=40).assert_rc(1)
    data = json.loads(r.out)
    messages = " ".join(s["message"] for s in data["steps"])
    assert "依赖缺失：xinput" in messages
    assert any(s["level"] == "error" for s in data["steps"])


def test_unknown_targets_and_usage(run):
    r = run("doctor", "nope").assert_rc(1)
    dump = r.out + r.err
    assert "不接受位置参数" in dump or "用法" in dump, r
    r = run("doctor", "volume", "nope").assert_rc(1)
    dump = r.out + r.err
    assert "不接受位置参数" in dump, r
    r = run("doctor", "plugin").assert_rc(1)
    assert "用法" in (r.out + r.err), r
