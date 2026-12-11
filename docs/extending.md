# 扩展

相邻的实现就是约定：照着放比读文档可靠。

## 加主题

`themes/colors/<名字>/` 放 `colors.toml`（只写真色值，派生色由 `lib/render.sh` 算）和 `preview.jpg`；
新产物在 `themes/render.conf` 加一行 `应用|模板|输出|重载|标记`。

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

参数走 `lib/core/args.sh`，再在 `bin/omakase` 的表里加一行并 `import`。多后端把探测与回落写在
实现里，调用方只看到一个函数；读配置用 `omakase_conf`。常驻进程用独立入口：`cmd_<名字>() { exec …; }`。

## 加常驻服务

`services/<名字>/` 只放 unit，叫 `omakase-<名字>.{service,timer}`；命令面注册成 `sys-<名字>`，
实现在 `lib/sys-<名字>.sh` 或 `lib/sys-<名字>/`（独立进程，如屏保服务的 `service.py`）。

## 写插件

见 [plugins/DESIGN.md](../plugins/DESIGN.md)：只调 `omakase` 命令、不 source `lib/`；
提供命令的唯一方式是 `plugin.conf` 的 `alias`。

## 自检

```bash
bash tests/run   # 纯 assert，用例自己把 XDG 指到临时目录
./tests/lint     # shellcheck + python 语法
omakase doctor   # 真实环境下的接线检查
```
