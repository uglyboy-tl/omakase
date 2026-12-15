"""全局 fixture：沙盒、CLI 调用器、stub 目录。用例里不要再写 setup 样板。

注意 import 顺序：support/ 只能靠这里把 tests/ 加进 sys.path，所以 import 放在
sys.path.insert 之后（ruff 的 E402 因此要豁免）。
"""

from __future__ import annotations

import os
import shutil
import sys
import tempfile
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent))

from support import bash_cov  # noqa: E402
from support.omakase import CLI, PY_LIB, REPO_ROOT, Result, Sandbox, run_cli, run_py, run_unit  # noqa: E402

# 只在覆盖率跑法里出现：让任何子 python 进程自动计入 coverage
PY_COV_SITECUSTOMIZE = """\
try:
    import coverage

    coverage.process_startup()
except Exception:  # 系统 python 没装 coverage 时静默跳过，不污染被测进程
    pass
"""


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
    """子 bash 里跑 lib/ 内部函数：`sh('import config\nomakase_conf volume_step')`。"""

    def _sh(code: str, *, stdin: str = "", env: dict[str, str] | None = None, timeout: int = 20):
        return run_unit(box, code, stdin=stdin, extra_env=env, timeout=timeout)

    return _sh


@pytest.fixture
def py(box: Sandbox):
    """跑 lib/python/ 下当命令用的脚本：`py("keys.py", "--align", stdin="a\tb")`。"""

    def _py(script: str, *argv: str, stdin: str = "", env: dict[str, str] | None = None):
        return run_py(box, script, *argv, stdin=stdin, extra_env=env)

    return _py


@pytest.fixture(scope="session")
def py_lib():
    """把 lib/python 加进 sys.path，让纯函数能直接 import 而不是起子进程。"""
    path = str(PY_LIB)
    if path not in sys.path:
        sys.path.insert(0, path)
    return PY_LIB


def pytest_addoption(parser: pytest.Parser) -> None:
    parser.addoption(
        "--product-cov",
        action="store_true",
        default=False,
        help="产品的覆盖率：python 子进程 + bash 行（uv run pytest --product-cov -n0）",
    )


def pytest_configure(config: pytest.Config) -> None:
    """`--product-cov`：给 pytest 自己、产品的 python 子进程、产品的 bash 都打开记录。"""
    if not config.getoption("--product-cov"):
        return
    # xdist 下每个 worker 会各自建一份数据并各自汇总，结果就是一堆接近 0% 的报告；提前挡住
    if hasattr(config, "workerinput") or str(config.getoption("numprocesses") or "0") != "0":
        raise pytest.UsageError("--product-cov 只能单核跑：加 -n0")

    import coverage

    source = [str(REPO_ROOT / "lib" / "python"), str(REPO_ROOT / "lib" / "sys-screensaver")]
    tmp = Path(tempfile.mkdtemp(prefix="omakase-cov."))
    config._product_cov = tmp

    site = tmp / "site"
    site.mkdir()
    (site / "sitecustomize.py").write_text(PY_COV_SITECUSTOMIZE)
    # 路径必须写绝对的：coverage 按子进程当时的 cwd 解析相对路径，写相对的会静默丢数据
    # （真实教训见 tests/README.md「覆盖率」）。
    rc = tmp / "coverage.rc"
    rc.write_text(
        f"""[run]
parallel = true
data_file = {tmp}/.coverage
source =
    {source[0]}
    {source[1]}
"""
    )
    extra = {"COVERAGE_PROCESS_START": str(rc), "COVERAGE_FILE": str(tmp / ".coverage")}
    extra["PYTHONPATH"] = os.pathsep.join(filter(None, [str(site), os.environ.get("PYTHONPATH")]))
    helper = tmp / "bash-env"
    helper.write_text(bash_cov.BASH_ENV.format(trace=tmp / "bash.trace"))
    extra["BASH_ENV"] = str(helper)

    config._product_cov_env = {key: os.environ.get(key) for key in extra}
    os.environ.update(extra)

    cov = coverage.Coverage(data_file=str(tmp / ".coverage"), source=source)
    cov.start()
    config._product_cov_instance = cov


def pytest_unconfigure(config: pytest.Config) -> None:
    tmp = getattr(config, "_product_cov", None)
    if tmp is None:
        return

    cov = config._product_cov_instance
    cov.stop()
    cov.save()

    for key, was in config._product_cov_env.items():
        if was is None:
            os.environ.pop(key, None)
        else:
            os.environ[key] = was

    print("\npython 子进程覆盖（lib/python、lib/sys-screensaver）：", file=sys.stderr)
    cov.combine()
    cov.report(skip_empty=True)

    trace = Path(tmp) / "bash.trace"
    trace.touch()
    print("\nbash 行覆盖（doctor / setup / vendor 不计入）：", file=sys.stderr)
    bash_cov.report(trace)
    shutil.rmtree(tmp, ignore_errors=True)
