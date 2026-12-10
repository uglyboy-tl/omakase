# 扩展

改之前先看一眼相邻的实现：本项目的文件组织本身就是约定，照着放比读文档可靠。

## 加一套主题

1. `themes/colors/<名字>/colors.toml` —— 只写真实色值（派生色由代码算），文件头注明来源与许可
2. `themes/colors/<名字>/preview.jpg` —— 选择界面的预览图（`themes/capture.sh` 是开发期截图工具）
3. `omakase ui-theme <名字>` 确认全部模板都渲染通过

新应用的产物要渲染，就在 `themes/render.conf` 加一行 `应用|模板|输出|重载|标记`，
模板放 `themes/templates/<应用>/`。

## 加一个开关

在 `lib/sys-toggles/<键>.sh` 写一个可执行脚本，实现四个子命令：

```
requires   空格分隔的外部命令（可选）
label      菜单里显示的名字
default    没有状态文件时的默认值 0|1
apply      套用状态：apply <0|1> [settle]
```

开关会被 `omakase ui-toggle` 自动发现。`settle` 表示登录时的批量套用 —— 那时组件可能还没起，
失败允许忽略；交互操作必须报错。

## 加一个命令

先判断它属于哪一层：**没有界面 + 人人要 + 会被复用** → `lib/api/<名字>/api.sh`；
否则就是 `lib/<命令名>.sh`。然后：

1. 写实现，导出一个 `<名字>_cli`（参数用 `lib/core/args`，帮助自动生成）
2. `bin/omakase` 的子命令表加一行，`import` 那个模块
3. 有人要手敲的，进 `ui-*`；只给 unit 用的，进 `sys-*`

实现里要读配置就用 `omakase_conf <键>`，要通知就 import `api/notify/api` —— 不要在命令里直接
调外部后端。

## 加一个常驻服务

`services/<分组>/` 放 unit + 它拉的脚本，脚本入口写成 `omakase sys-<名字>`
（`bin/omakase` 里注册），这样单元里不出现路径。unit 文件名必须全局唯一。

## 写插件

插件是"可被整体拿掉"的单元，规则与边界见 [plugins/DESIGN.md](../plugins/DESIGN.md)：
插件用 `omakase` 的命令做一切，不能 source `lib/`；提供命令的唯一方式是 `plugin.conf` 的 `alias`。

## 改完自检

```bash
bash tests/run      # 纯 assert 的用例，8 个文件
./tests/lint        # shellcheck（warning 及以上）+ python 语法
omakase doctor      # 真实环境下的接线检查
```

非平凡逻辑（分支、解析、金钱/安全路径）请留断言 —— 测试不引框架，直接 `eq` / `check`。
