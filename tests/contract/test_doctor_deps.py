"""doctor 的组件依赖表：三列格式、--missing 是子集、退出码只看 core。"""

from __future__ import annotations

import pytest


@pytest.fixture(scope="module")
def deps(run_shared) -> list[str]:
    """`doctor deps` 的完整清单（一次调用，多条用例共用）。"""
    return run_shared("doctor", "deps").assert_rc(0).out_lines


@pytest.fixture(scope="module")
def missing(run_shared) -> list[str]:
    return run_shared("doctor", "deps", "--missing").out_lines


def test_each_dependency_has_three_columns(deps: list[str]):
    bad = [line for line in deps if line.count("\t") != 2]
    assert not bad, bad


def test_core_dependency_with_python3_present(deps: list[str]):
    assert "core\tpython3\tpresent" in "\n".join(deps)


def test_missing_is_subset_of_full_list(deps: list[str], missing: list[str]):
    assert set(missing) <= set(deps), sorted(set(missing) - set(deps))
    assert not [line for line in missing if "\tpresent" in line], missing


def test_exit_code_depends_on_core_only(run_shared, missing: list[str]):
    core_missing = [line for line in missing if line.split("\t")[0:1] == ["core"]]
    expected = 1 if core_missing else 0
    assert run_shared("doctor", "deps", "--missing").rc == expected, core_missing


@pytest.mark.parametrize("argv", [("doctor", "deps", "watch"), ("doctor", "deps", "--bogus")])
def test_extra_positional_is_usage_error(run_shared, argv: tuple[str, ...]):
    run_shared(*argv).assert_rc(1)


def test_library_dependency_is_declared_by_screensaver(deps: list[str]):
    assert any(line.startswith("sys/screensaver\tlib:Xss\t") for line in deps), deps


def test_component_requirements_are_aggregated(deps: list[str]):
    text = "\n".join(deps)
    assert "sys/volume\twpctl|pactl|amixer\t" in text
    assert "sys/notify\tnotify-send\t" in text
    assert "sys/screenshot\tmaim\t" in text
    assert "toggle/bluetooth\tbluetoothctl\t" in text
    assert "toggle/touchpad\txinput\t" in text
    assert "wallpaper/feh\tfeh\t" in text
    assert "render\trofi\t" in text
