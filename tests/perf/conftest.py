"""perf 只在单核跑：pytest-benchmark 在并行环境会关闭测量，数字没了还容易被看成通过。"""

from __future__ import annotations

import pytest


@pytest.fixture(autouse=True)
def single_core_only(request: pytest.FixtureRequest) -> None:
    if hasattr(request.config, "workerinput"):
        pytest.skip(
            "性能护栏要单核跑（xdist 会禁用 pytest-benchmark 的测量）：uv run pytest -m perf -n0"
        )
