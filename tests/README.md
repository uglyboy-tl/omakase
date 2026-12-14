# tests

唯一入口 `./tests/run`（子命令用仓库自己的 `args`）。用例分三层，支撑代码在 `support/`。

```bash
./tests/run                    # 改完代码跑这条：格式化改过的文件 → 静态检查 → 全部用例
./tests/run check              # 只读版（CI / agent 用），--check 同义
./tests/run pytest -k plugin   # 参数直通 pytest（-x / -n0 / -m env / -m slow）
./tests/run cov [--bash|--py]  # 覆盖率：bash 行 + python 子进程
./tests/run perf               # 性能护栏，单核
```

选项跟在子命令后面；位置参数（测试路径）可以不带子命令。默认 `-n auto`：用例靠 `box` 沙盒隔离，
并行安全；复现问题用 `-n0`。

## 分层

| 目录 | 放什么 | 怎么测 |
|---|---|---|
| `contract/` | 用户能观察到的行为 | 只通过 `bin/omakase` 子进程 |
| `unit/` | CLI 触达不到的逻辑 | python 直接 import，bash 内部函数用 `bash -c` 包一层 |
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
| `sh` / `py` | 子 bash 调 `lib/` 内部函数 / 跑 `lib/python/` 的命令脚本 |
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
  与「惰性加载被破坏」。
- **min ÷ `omakase -v` 的 min**（pytest-benchmark）：外部 fork 不体现在命令数上，只能看耗时。
  取 min 而非均值：负载只拖慢个别 run。跨机器不误报，所以「一起变慢」要靠本地基线对比
  （`--benchmark-save` / `--benchmark-compare-fail=min:20%`）。

预算写在 `tests/perf/budgets.txt`（每行一个命令：进程上限 / 命令数上限 / 耗时倍数上限 / 用法 / 说明），
`budgets.py` 只负责解析。它是**回归护栏不是目标值**：合理地增加层数时连同实测一起改这个文件。
抓不到的：单次 ±1ms 的 fork、表外命令、真实硬件上的慢（`-m env`）。

## 覆盖率

实现分别在 `support/cov.sh`（bash 行）与 `Sandbox`（python 子进程），改之前先读那两处的注释。
低于 40% 的文件会列出未覆盖行号；剩下的缺口见 `docs/todo.md`。

## VS Code

配置在 `.vscode/settings.json`，烧杯图标直接可用。要动它时：解释器必须是 `.venv/bin/python`
（扩展执行测试走 `run_pytest_script.py`，`pytestPath` 只影响发现），改完 Reload Window
（它会缓存解释器路径）；别用 `pytestArgs` 的 `-m` 覆盖 `pytest.ini`，perf / env / slow 不进测试树。

## 不在自动化范围

- `bin/omakase-setup`：改系统状态，靠 `--dry-run` 人工过。
- `vendor/`：第三方。
- 端到端（`setup → 渲染 → doctor → uninstall`）：见 `docs/known-issues.md`。

## 两条别改的行为

1. **`sys-session` 无事可做也退 0**：调用方是 oneshot unit（`RemainAfterExit=yes`），非 0 就是 failed，
   而「还没选壁纸」是正常状态。
2. **`menu` 的未知页由 `args` 的子命令校验报错**（与 `power` / `plugin` 一致）：报错必须在 `ui_boot` 之前，
   否则会被 gui 后端的 `log.redirect` 吞掉。
