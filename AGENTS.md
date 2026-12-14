# AGENTS.md

给在这个仓库里写代码的 agent（以及人）的约定。结构与边界见 [docs/architecture.md](docs/architecture.md)，
插件规则见 [plugins/DESIGN.md](plugins/DESIGN.md)，测试细则见 [tests/README.md](tests/README.md)。

## 核心原则

1. **合理抽象**：重复到第三次再抽；抽象要能一句话说清，说不清说明切错了。
2. **不过度设计**：这个项目只在本机长期使用。不为多用户、多平台、插件化或可配置预留结构，
   需求真到了再加。
3. **结构与命名达意**：函数名用动词、变量名说明它装什么，一个文件只做一件事。
   看不懂就先改名或拆分，不要靠注释解释代码。
4. **适度性能**：壳程序（入口、菜单、状态行）要薄——少一次 fork、少加载一个模块都算；
   但不为微小收益牺牲可读性。
5. **文档与注释从简**：一个事实只写一处；注释写「为什么」，文档写规则与判据（判据见下文
   「文档与注释」）。
6. **重大问题先看成熟做法**：标准库、系统工具、上游已有实现优先；确实没有才自己写，
   并在注释里写清为什么。

## 环境与检查

测试与工具用的 `.venv`（产品运行不依赖它；依赖与工具配置都在 `pyproject.toml`，
`uv sync` 建环境，`uv.lock` 锁版本）：

```bash
uv sync                             # 首次 / 改了 pyproject 之后
uv run pre-commit run --all-files    # 静态检查 + 格式化（钩子清单见 .pre-commit-config.yaml）
uv run pytest                       # 全部用例（449 条，~15 秒），参数直通 pytest
```

- 检查与格式化只有 `.pre-commit-config.yaml` 一处定义；钩子里的工具一律 `uv run --frozen <工具>`，
  版本来自 `uv.lock`，与 IDE 同一份。钩子会顺手修能修的，它改了文件就说明有东西不合规。
  CI 要只读时加 `--show-diff-on-failure`。
- 只格式化**改动过的文件**用 `pre-commit run --files <路径…>`；不要重排整个仓库（纯空白 diff 会淹没改动）。
- `lib/core/` 是 bashlet 上游逐字拷贝：只接受 shellcheck，不参与 shfmt。

## 改代码时

- 用 `edit` / `write` 改文件，不要用 sed/perl 批量重写 —— diff 要能看懂。
- **不碰暂存区与提交**：不执行 `git add` / `git reset` / `git stash` / `git commit`，哪些改动进暂存由人决定。
- 非平凡逻辑（分支、解析、安全/金钱路径）留断言：`tests/unit/`，不引测试框架以外的依赖。
- `declare -n pos=$(...)` 这种写法必触发 SC2155，而拆成两句会变成给目标变量赋值；
  所以统一用 `# shellcheck disable=SC2155` 关掉，不必要的地方不要解释理由。
- 新增命令的命名与注册方式见 `docs/extending.md`「加命令」。
- 插件只能调 `omakase` 子命令，规则见 `plugins/DESIGN.md`。
- 产品级硬约束（X11 only / 不装软件 / 不写回仓库）见 `README.md`。

## 文档与注释

注释说「为什么」（不这样做会坏在哪）；`docs/` 说规则、判据与代价；`README` 说使用者看得到的部分。

- **一个事实只写一处**：别处留链接；解释上游或别的层也一样，只在源头写一次。
- **会漂移的不进注释**：命令名、文件清单、数字、路径都指向唯一权威处（`omakase --help`、
  `defaults.conf`、`budgets.txt`、`docs/`）。
- **只写「为什么」**：删掉这条注释后代码仍显然 → 该删；写的是「是什么」 → 改名或拆函数。

## 常用命令

```bash
omakase --help                 # 命令清单
omakase doctor deps --missing  # 机器可读的依赖缺口
```
