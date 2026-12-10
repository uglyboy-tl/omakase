# AGENTS.md

给在这个仓库里写代码的 agent（以及人）的约定。项目结构与边界见 [docs/architecture.md](docs/architecture.md)，
插件规则见 [plugins/DESIGN.md](plugins/DESIGN.md)。

## 格式化与静态检查

**Shell** —— shfmt（本机 v3.15，写法固定为 2 空格缩进、case 缩进、重定向后空格）：

```bash
shfmt -d -i 2 -ci -sr -ln bash <改过的脚本>   # 只看 diff
shfmt -w -i 2 -ci -sr -ln bash <改过的脚本>   # 落地
```

- **只格式化这次改过的文件。** 不要一次性重排整个仓库 —— 会产生几十个文件的纯空白 diff。
- 两个例外，任何时候都不要格式化：
  - `lib/core/` —— 与 bashlet 上游逐字一致（只在 import 出处与中文错误串上有差异）
  - `bin/dwall` —— GPL-3.0 fork，改它要单独说清
- `services/sys-screensaver/idle-screensaver.sh` 与 `plugins/powermenu/powermenu` 目前是 tab 缩进；
  改到它们时顺带用上面的命令归一。

关联数组下标里的 `/` 会被 shfmt 当运算符加空格（`${a[$id/name]}` → `${a[$id / name]}`，查表 key 就变了）。
写成带引号的下标，shfmt 就不动它：`${a["$id/name"]}`。

**Python** —— uv + ruff（配置在 `ruff.toml`，显式写死，不继承用户全局配置）：

```bash
uvx ruff check lib/py           # 本机已装 ruff 时可直接 ruff check lib/py
uvx ruff format --check lib/py
uvx ruff format lib/py
```

`lib/py/` 全部 snake_case；被当命令跑的那几个靠执行位（755）区分，不靠文件名。

**项目自带的检查**（改完必跑）：

```bash
./tests/lint      # shellcheck（warning 及以上，-e SC2012,SC2016）+ python 编译
bash tests/run    # 纯 assert 的用例，每个用例自己把 XDG 指到临时目录
omakase doctor    # 真实环境下的接线检查
```

## 改代码时

- 用 `edit` / `write` 改文件，不要用 sed/perl 批量重写 —— diff 要能看懂。
- 注释只写「为什么」，不写变更日志（不要「原来」「以前」「改成」这类）。
- 非平凡逻辑（分支、解析、安全/金钱路径）留断言：`tests/*-test.sh`，不引框架，直接 `eq` / `check`。
- 新增命令 = `lib/<命令名>.sh` 导出 `<名字>_cli` + `bin/omakase` 表里加一行；只给 unit 用的进 `sys-*`。
- 插件只能用 `omakase` 的子命令，不能 source `lib/`；提供命令的唯一方式是 `plugin.conf` 的 `alias`。
- 不装软件（只检测）、不写回仓库（产物进 XDG）、不碰用户已有配置（覆盖前备份）。

## 常用命令

```bash
omakase --help                 # 命令清单的唯一来源
omakase plugin list            # 插件状态
omakase doctor deps --missing      # 机器可读的依赖缺口
./bin/omakase-setup --dry-run  # 安装器只打印会做什么
```
