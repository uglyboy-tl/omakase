# tests

没有自己的命令入口：用例就是 `uv run pytest`，静态检查与格式化就是 `uv run pre-commit`
（日常命令见 [AGENTS.md](../AGENTS.md)，配置在 `pyproject.toml` / `.pre-commit-config.yaml`）。
这里只记 pytest 自己不会告诉你的两件事：

```bash
uv run pytest -m perf -n0         # 性能护栏，必须单核（xdist 会禁用 pytest-benchmark 的测量）
uv run pytest --product-cov -n0   # 覆盖率：python 子进程 + bash 行
```

**用例顺序默认被打乱**（`pytest-randomly`）：失败会打印 seed，用 `--randomly-seed=<n>` 复现；
需要固定顺序时加 `-p no:randomly`。

## 分层

| 目录 | 放什么 | 怎么测 |
|---|---|---|
| `contract/` | 用户能观察到的行为 | 只通过 `bin/omakase` 子进程 |
| `unit/` | CLI 触达不到的逻辑 | python 直接 import，bash 内部函数用 `bash -c` 包一层；解析器另上 hypothesis 属性测试 |
| `perf/` | 性能护栏（marker `perf`，默认不跑） | 见下 |

判断标准：**用户能观察到什么**。能观察到 → `contract/`；只有函数返回值、排序细节、内部分支 → `unit/`。

## 四条规矩

1. **只断言四种东西**：退出码、关键输出行、沙盒里的产物、stub 收到的调用序列。不比对帮助文案全文。
2. **不 mock 到 `lib/` 内部函数**：那测的是实现，重构就红。只有 CLI 真的触达不到时才用 `sh()`。
3. **新功能先加用例再写实现**。
4. **不写 setup 样板**：`conftest.py` 已有的 fixture 够用。

## fixture

| fixture | 用途 |
|---|---|
| `box` | 沙盒：`HOME` 与 XDG 根指向 `tmp_path`，`PATH` 只留 stub |
| `run` / `run_shared` | 调 `bin/omakase`；`run_shared` 是模块级共享沙盒，只给只读命令 |
| `sh` / `py` | 子 bash 调 `lib/` 内部函数 / 跑 `lib/`、`menu/python/` 或 `themes/python/` 的命令脚本 |
| `stub` / `script` | 假外部命令（空实现 / 自定义逻辑），调用记进 `box.called()` |
| `repo` | 仓库根（只读） |

`Result` 有 `assert_rc` / `assert_out` / `assert_err` / `assert_no_crash`，失败时附一行可粘贴的复现命令。
写配置用 `box.write_conf("键=值\n")`；菜单交互用 `support/fakes.py` 的 `fake_rofi(...)`。

## 沙盒

`AUTOSTUB` 里的命令默认被换成空 stub：忘了 stub 时宁可什么也不做，也不要关真实桌面。
写新用例时两个坑：验「后端没装」要用 `bare_env()`（光 unlink 不够，真二进制还在 `/usr/bin`）；
gui 后端的输出会被重定向进日志，断言「用户看到的话」要用 `box.logs_text()` 或钉住 `SELECTOR_UI`。

## 性能护栏

优化都是结构性的（惰性加载、少 fork），所以断两类可移植指标：

- **结构**：bash 进程数、执行命令数、碰过哪些文件（`support/trace.py`）。零抖动，守「多了一层进程」
  与「惰性加载被破坏」。常驻进程用 `trace_soak` 跳过启动阶段、量一段空闲窗口（`budgets.txt` 的 idle 行）。
- **min ÷ `omakase -v` 的 min**（pytest-benchmark）：外部 fork 不体现在命令数上，只能看耗时。
  取 min 而非均值：负载只拖慢个别 run。跨机器不误报，所以「一起变慢」要靠本地基线对比
  （`--benchmark-save` / `--benchmark-compare-fail=min:20%`）。

预算写在 `tests/perf/budgets.txt`（每行一个命令：进程上限 / 命令数上限 / **实测**耗时倍数 / 用法 / 说明），
`budgets.py` 只负责解析；倍数一栏写真实值，允许的波动是 `budgets.py` 的 `TOLERANCE`（比例）
再加一笔 `NOISE_MS`（绝对毫秒）——噪声是调度抖动，不随命令耗时等比放大。它是**回归护栏不是目标值**：合理地增加层数时连同实测一起改这个文件。
刷新实测值时别整表共用一个开头的基线（CPU 冷/热会让基线漂 15%+）：每条命令紧邻测一次 `omakase -v`
基线，取 3 批 min 的中位数再写进表里。
抓不到的：单次 ±1ms 的 fork、表外命令、真实硬件上的慢（`-m env`）。

## 覆盖率

`uv run pytest --product-cov -n0` 一条命令出两份：python 走 coverage（含被测的每个子进程），
bash 走 `BASH_ENV` + xtrace。`lib/core/` 是 bashlet 上游逐字拷贝、由上游测试负责，不计入 bash 覆盖率。
实现分别在 `support/product_cov.py` 与 `support/bash_cov.py`，采集细节写在那里。
低于 40% 的文件会列出未覆盖行号；剩余缺口见 `docs/todo.md`。

踩过的坑：coverage 在子进程**退出时**按当时的 cwd 解析 `source`，而被测子进程几乎都不在仓库根，
所以那几处路径一律写绝对——写相对的会静默丢掉大部分数据（曾经把 41% 报成 77%）。

## VS Code

配置在 `.vscode/settings.json`，烧杯图标直接可用。要动它时：解释器必须是 `.venv/bin/python`
（扩展执行测试走 `run_pytest_script.py`，`pytestPath` 只影响发现），改完 Reload Window
（它会缓存解释器路径）；别用 `pytestArgs` 的 `-m` 覆盖 `pyproject.toml` 里的过滤，perf / env / slow 不进测试树。

## 不在自动化范围

- `tools/` 开发工具（如 `capture.sh`）：不是运行时产品，不写测试。
- `bin/omakase-setup`：改系统状态，靠 `--dry-run` 人工过。
- `vendor/`：第三方。
- 端到端（`setup → 渲染 → doctor → uninstall`）：见 `docs/known-issues.md`。

## 两条别改的行为

1. **`sys-session` 无事可做也退 0**（理由见 [architecture.md](../docs/architecture.md)「会话初始化」）。
2. **`menu` 的未知页由 `args` 的子命令校验报错**（与 `power` / `plugin` 一致）：报错必须在 `page_ui_init` 之前，
   否则会被 gui 后端的 `log.redirect` 吞掉。
