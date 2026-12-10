# 扩展

先看一眼相邻的实现：文件组织本身就是约定，照着放比读文档可靠。

## 加主题

`themes/colors/<名字>/` 放 `colors.toml`（只写真实色值，派生色由 `lib/render.sh` 算）
和 `preview.jpg`；`omakase ui-theme <名字>` 确认能渲染。

新的产物在 `themes/render.conf` 加一行 `应用|模板|输出|重载|标记`，模板放 `themes/templates/`。

## 加开关

`lib/sys-toggles/<键>.sh` 实现四个子命令，`omakase ui-toggle` 自动发现：

```
requires | label | default | apply <0|1> [settle]
```

`settle` 是登录时的批量套用，组件可能还没起，失败可忽略；交互必须报错。要等某个组件
（比如 polybar 窗口）就自己在这个脚本里等。

## 加命令

按**谁来调**选层：

| 调用方 | 实现 | 命令名 |
|---|---|---|
| 人、菜单、插件、unit 都可能调 | `lib/api/<名字>/api.sh` 或 `lib/<名字>.sh` | 无前缀 |
| 人手动操作（选一个、看一眼、翻个开关） | `lib/ui-<名字>.sh` | `ui-<名字>` |
| 只由 unit 或安装器调 | `lib/sys-<名字>.sh` | `sys-<名字>` |

参数一律走 `lib/core/args`（`--help` 自动生成），然后在 `bin/omakase` 的子命令表加一行并
`import`。有多后端的把探测与回落写在实现里，调用方只看到一个函数；读配置用 `omakase_conf`，
发消息 import `api/notify`，不要直接调外部后端。

## 加常驻服务

`services/<名字>/` 只放 unit，叫 `omakase-<名字>.{service,timer}`；实现写 `lib/sys-<名字>.sh`，
命令面注册成 `sys-<名字>`。单元里只出现命令、不出现脚本路径，仓库放哪都行。

## 写插件

见 [plugins/DESIGN.md](../plugins/DESIGN.md)：插件只调 `omakase` 命令，不 source `lib/`；
提供命令的唯一方式是 `plugin.conf` 的 `alias`。

## 自检

```bash
bash tests/run   # 纯 assert 的用例
./tests/lint     # shellcheck + python 语法
omakase doctor   # 真实环境下的接线检查
```

非平凡逻辑（分支、解析、安全路径）留断言：不引框架，直接 `eq` / `check`。
