"""doctor 整体契约：框架分节、--json 结构、退出码与输出分离。"""

from __future__ import annotations

import json

from support.omakase import Sandbox


def test_json_has_sections_counts_and_exit_matches_bad(run):
    r = run("doctor", "--json", timeout=40)
    assert r.rc in (0, 1), r
    data = json.loads(r.out)
    assert data["title"].startswith("omakase ")
    assert data["version"]
    assert data["ok"] is (data["counts"]["bad"] == 0)
    assert r.rc == (0 if data["ok"] else 1)
    names = [s["name"] for s in data["sections"]]
    assert names == [
        "核心与路径",
        "配置",
        "组件能力",
        "插件与开关",
        "主题与渲染",
        "菜单接线",
        "产物",
    ], names
    for section in data["sections"]:
        assert section["key"]
        for item in section["items"]:
            assert item["level"] in {"ok", "note", "bad"}
            assert item["item"]
            assert item["message"]


def test_json_reports_bad_config_and_exit_1(run, box: Sandbox):
    box.write_conf("not_a_key=1\n")
    r = run("doctor", "--json", timeout=40)
    r.assert_rc(1)
    data = json.loads(r.out)
    assert data["ok"] is False
    assert data["counts"]["bad"] >= 1
    config = next(s for s in data["sections"] if s["name"].startswith("配置"))
    bad = [i for i in config["items"] if i["level"] == "bad"]
    assert any("未知 key" in i["message"] for i in bad), bad
    assert all(i.get("hint") for i in bad), bad


def test_human_exit_code_follows_bad_items(run, box: Sandbox):
    box.write_conf("not_a_key=1\n")
    r = run("doctor", timeout=40)
    r.assert_rc(1)
    assert "✗" in r.out
    assert "未知 key" in r.out


def test_human_is_diagnosis_first_and_verbose_lists_all(run, box: Sandbox):
    box.write_conf("not_a_key=1\n")
    concise = run("doctor", timeout=40).assert_rc(1)
    assert "修复：" in concise.out
    assert "ui_font_family" not in concise.out, "默认不应铺开配置明细"
    verbose = run("doctor", "--verbose", timeout=40).assert_rc(1)
    assert "ui_font_family" in verbose.out
    assert "修复：" in verbose.out


def test_help_lists_json_and_verbose_options(run):
    r = run("doctor", "--help").assert_rc(0)
    assert "--json" in r.out, r
    assert "--verbose" in r.out, r
