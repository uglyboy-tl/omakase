# 扩展

相邻的实现就是约定：照着放比读文档可靠。

## 加主题

一个主题 = `colors/<名字>/colors.toml`（只写真色值，派生色由 `themes/render.sh` 算）+ 可选的 `preview.jpg`。
放两处之一：

| 想做什么 | 放哪 |
|---|---|
| 贡献给仓库 | `themes/colors/<名字>/` |
| 自己用 | `~/.config/omakase/themes/colors/<名字>/` |

两处同名时**用户目录整只覆盖**仓库那份（不合并键），`omakase ui-theme --list` 只列一次。
用户目录的 `themes/templates/` 也一样，同名模板优先于仓库模板。

覆盖时 `colors.toml` 要写全模板用到的键（照抄一份仓库主题最稳）：少键的后果是渲染直接失败，
报「引用了未定义的变量」，而不是悄悄少一行颜色。`preview.jpg` 是例外 —— 用户主题没铺时
`omakase ui-theme --preview` 会回落到仓库同名主题的预览图。

新产物（换模板 / 加一个应用）不在这里做：写到 `themes/render.conf`（仓库）或某个插件的
`render.conf`（`plugins/<id>/render.conf`，模板相对插件目录）即可。
只想换一份模板、不想动仓库时，把它放进 `~/.config/omakase/themes/templates/` 下同名路径即可覆盖。

## 加开关

开关是插件的一个面：`plugins/<id>/` 放 `plugin.conf`（`id`/`name` 必填）+ 可执行的 `toggle`，
`omakase plugin toggle` 自动发现。

```
toggle requires          # 依赖，空格分隔，a|b 择一；空 = 无额外依赖
toggle <0|1> [settle]    # 置状态，退出 0 = 已生效
```

依赖与「后端在不在跑」的探测都写在这里，引擎不猜。状态存 `$XDG_STATE_HOME/omakase/plugins/<id>.toggle`，
默认关；脚本返回 0 才落盘。`settle` 是登录时的批量重放（组件可能还没起，失败忽略）；交互时失败必须报。

一个插件可以只有 `toggle`（`polybar-float` 就是），也可以同时有 `bin` 干活、`toggle` 管开关。

## 加命令

| 谁来调 | 实现 | 命令名 |
|---|---|---|
| 人、菜单、插件、unit | `lib/api/<名字>/api.sh` 或 `lib/<名字>.sh` | 无前缀 |
| 人手动操作 | `lib/ui-<名字>.sh` | `ui-<名字>` |
| 只由 unit 或安装器 | `lib/sys-<名字>.sh` | `sys-<名字>` |

参数走 `lib/core/args.sh`；在 `bin/omakase` 的注册表里加一行：本进程函数用 `args.add_subcommand`，
实现来自别的模块用 `args.add_subcommand_from`，独立命令用 `args.add_subcommand_exec`。
多后端把探测与回落写在实现里，调用方只看到一个函数；读配置用 `omakase_conf`。

## 加常驻服务

`services/<名字>/` 只放 unit，叫 `omakase-<名字>.{service,timer}`；命令面注册成 `sys-<名字>`，
实现在 `lib/sys-<名字>.sh` 或 `lib/sys-<名字>/`（独立进程，如屏保服务的 `service.py`）。

## 写插件

见 [plugins/DESIGN.md](../plugins/DESIGN.md)：只调 `omakase` 命令、不 source `lib/`；
提供命令的唯一方式是 `plugin.conf` 的 `alias`。

## 自检

```bash
./tests/run          # 格式化 → 静态检查 → 全部用例（沙盒见 tests/README.md）
./tests/run check    # 只读版：CI 用
./tests/run lint     # 只做静态检查
./tests/run format   # 格式化改过的文件
omakase doctor       # 真实环境下的接线检查
```
