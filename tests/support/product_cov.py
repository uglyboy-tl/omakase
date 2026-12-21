"""`--product-cov` 的 pytest 接线：产品覆盖率（python 子进程 + bash 行）。

由 tests/conftest.py 的 pytest_addoption / configure / unconfigure 调用。
"""

from __future__ import annotations

import os
import shutil
import sys
import tempfile
from pathlib import Path

import pytest

from support import bash_cov
from support.omakase import REPO_ROOT

# 只在覆盖率跑法里出现：让任何子 python 进程自动计入 coverage
PY_COV_SITECUSTOMIZE = """\
try:
    import coverage

    coverage.process_startup()
except Exception:  # 系统 python 没装 coverage 时静默跳过，不污染被测进程
    pass
"""


def addoption(parser: pytest.Parser) -> None:
    parser.addoption(
        "--product-cov",
        action="store_true",
        default=False,
        help="产品的覆盖率：python 子进程 + bash 行（uv run pytest --product-cov -n0）",
    )


def configure(config: pytest.Config) -> None:
    """`--product-cov`：给 pytest 自己、产品的 python 子进程、产品的 bash 都打开记录。"""
    if not config.getoption("--product-cov"):
        return
    # xdist 下每个 worker 会各自建一份数据并各自汇总，结果就是一堆接近 0% 的报告；提前挡住
    if hasattr(config, "workerinput") or str(config.getoption("numprocesses") or "0") != "0":
        raise pytest.UsageError("--product-cov 只能单核跑：加 -n0")

    import coverage

    source = [str(REPO_ROOT / "lib"), str(REPO_ROOT / "themes" / "python")]
    tmp = Path(tempfile.mkdtemp(prefix="omakase-cov."))
    setattr(config, "_product_cov", tmp)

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

    setattr(config, "_product_cov_env", {key: os.environ.get(key) for key in extra})
    os.environ.update(extra)

    cov = coverage.Coverage(data_file=str(tmp / ".coverage"), source=source)
    cov.start()
    setattr(config, "_product_cov_instance", cov)


def unconfigure(config: pytest.Config) -> None:
    tmp = getattr(config, "_product_cov", None)
    if tmp is None:
        return

    cov = getattr(config, "_product_cov_instance")
    cov.stop()
    cov.save()

    for key, was in getattr(config, "_product_cov_env").items():
        if was is None:
            os.environ.pop(key, None)
        else:
            os.environ[key] = was

    print("\npython 子进程覆盖（lib、themes/python）：", file=sys.stderr)
    cov.combine()
    cov.report(skip_empty=True)

    trace = Path(tmp) / "bash.trace"
    trace.touch()
    print("\nbash 行覆盖（doctor / setup / core / vendor 不计入）：", file=sys.stderr)
    bash_cov.report(trace)
    shutil.rmtree(tmp, ignore_errors=True)
