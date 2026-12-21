"""全局 fixture：沙盒、CLI 调用器、stub 目录。用例里不要再写 setup 样板。

注意 import 顺序：support/ 只能靠这里把 tests/ 加进 sys.path，所以 import 放在
sys.path.insert 之后（ruff 的 E402 因此要豁免）。
"""

from __future__ import annotations

import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent))

from support import product_cov  # noqa: E402
from support.omakase import CLI, PY_DIRS, REPO_ROOT, Result, Sandbox, run_cli, run_py, run_unit  # noqa: E402


@pytest.fixture(scope="session")
def repo() -> Path:
    """仓库根（被测对象的所在地，永远只读）。"""
    return REPO_ROOT


@pytest.fixture(scope="session")
def cli() -> Path:
    return CLI


@pytest.fixture
def box(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Sandbox:
    """把所有 XDG 根与 HOME 指到临时目录，测试碰不到真实配置。"""
    sandbox = Sandbox(tmp_path / "box")
    for key, value in sandbox.env().items():
        monkeypatch.setenv(key, value)
    return sandbox


@pytest.fixture
def run(box: Sandbox):
    """调用 bin/omakase：`run("ui-theme", "--list")` -> Result。"""

    def _run(
        *argv: str,
        stdin: str = "",
        timeout: int = 20,
        env: dict[str, str] | None = None,
    ) -> Result:
        return run_cli(box, list(argv), stdin=stdin, timeout=timeout, extra_env=env)

    return _run


@pytest.fixture(scope="module")
def run_shared(tmp_path_factory: pytest.TempPathFactory):
    """模块级共用沙盒的 `run`：只给只读命令用（会写状态的用 `box`，共用目录会互相看见产物）。"""
    sandbox = Sandbox(tmp_path_factory.mktemp("shared"))

    def _run(
        *argv: str,
        stdin: str = "",
        timeout: int = 20,
        env: dict[str, str] | None = None,
    ) -> Result:
        return run_cli(sandbox, list(argv), stdin=stdin, timeout=timeout, extra_env=env)

    return _run


@pytest.fixture
def stub(box: Sandbox):
    """`stub("systemctl")` 在沙盒 PATH 里放一个假命令，参数记到 box.called()。"""
    return box.stub


@pytest.fixture
def script(box: Sandbox):
    """写一个有自定义逻辑的 stub：`script("pgrep", "exit 1\\n")`。"""

    def _script(name: str, body: str):
        path = box.bin / name
        path.write_text("#!/usr/bin/env bash\n" + body)
        path.chmod(0o755)
        return path

    return _script


@pytest.fixture
def sh(box: Sandbox):
    """子 bash 里跑 lib/ 内部函数：`sh('import config/engine\nomakase_conf volume_step')`。"""

    def _sh(code: str, *, stdin: str = "", env: dict[str, str] | None = None, timeout: int = 20):
        return run_unit(box, code, stdin=stdin, extra_env=env, timeout=timeout)

    return _sh


@pytest.fixture
def py(box: Sandbox):
    """跑 lib、menu/python 或 themes/python 下当命令用的脚本：`py("ui_keys.py", "--align", stdin="a\tb")`。"""

    def _py(script: str, *argv: str, stdin: str = "", env: dict[str, str] | None = None):
        return run_py(box, script, *argv, stdin=stdin, extra_env=env)

    return _py


@pytest.fixture(scope="session")
def py_lib():
    """把 lib、menu/python 与 themes/python 加进 sys.path，让纯函数能直接 import 而不是起子进程。"""
    for path in PY_DIRS:
        text = str(path)
        if text not in sys.path:
            sys.path.insert(0, text)
    return PY_DIRS


def pytest_addoption(parser: pytest.Parser) -> None:
    product_cov.addoption(parser)


def pytest_configure(config: pytest.Config) -> None:
    product_cov.configure(config)


def pytest_unconfigure(config: pytest.Config) -> None:
    product_cov.unconfigure(config)
