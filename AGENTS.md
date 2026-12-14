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
5. **文档与注释从简**：语义代码能说清的不写注释；注释写「为什么」；文档面向未来（规则、判据、
   用法），不记录当前状态，也不写「以前怎样」。轻细节，重原则。
6. **重大问题先看成熟做法**：标准库、系统工具、上游已有实现优先；确实没有才自己写，
   并在注释里写清为什么。

## 环境与检查

测试与工具用的 `.venv`（产品运行不依赖它；IDE 与命令行共用，避免依赖版本漂移）：

```bash
uv venv --python /usr/bin/python3 .venv && uv pip install -r tests/requirements-dev.txt
./tests/run            # 改完代码跑这条：自动修格式 → 静态检查 → 全部用例
./tests/run check      # 只读版（CI / agent 用）：格式不合规就红，不改工作区
```

- `./tests/run` 会**改文件**（格式化），`check` 不会。其余子命令见 `./tests/run --help`。
- 只格式化**这次改过的文件**，不要重排整个仓库（纯空白 diff 会淹没改动）。
- 格式化器的参数与 `lib/core/` 的豁免都在 `tests/support/format.sh`，不要手敲。

## 改代码时

- 用 `edit` / `write` 改文件，不要用 sed/perl 批量重写 —— diff 要能看懂。
- 非平凡逻辑（分支、解析、安全/金钱路径）留断言：`tests/unit/`，不引测试框架以外的依赖。
- 新增命令 = `lib/<命令名>.sh` 导出 `<名字>_cli` + `bin/omakase` 表里加一行；只给 unit 用的进 `sys-*`。
- 插件只能用 `omakase` 的子命令，不能 source `lib/`；提供命令的唯一方式是 `plugin.conf` 的 `alias`。
- `lib/python/` 全 snake_case；被当命令跑的那几个靠执行位区分，不靠文件名。
- 不装软件（只检测）、不写回仓库（产物进 XDG）、不碰用户已有配置（覆盖前备份）。

## 常用命令

```bash
omakase --help                 # 命令清单的唯一来源
omakase doctor deps --missing  # 机器可读的依赖缺口
./bin/omakase-setup --dry-run  # 安装器只打印会做什么
```
