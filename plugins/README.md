# 插件

设计与字段语义见 [`DESIGN.md`](DESIGN.md)；本文只讲操作：目录里放什么、怎么启用、装到哪里去。

一个插件就是一个目录加一份声明，目录里放它自己要装配的东西。第一方插件在
`plugins/`，用户自己的放 `~/.config/omakase/plugins/`，两边结构完全一致；
同 id 时用户目录优先，用来改造某个第一方插件而不动仓库。

**身份是 `plugin.conf` 里的 `id`，不是目录名**：目录可以随便重命名，
`plugin run` / 启用列表 / 生成物里的段落标记都只认 `id`。同 id 出现在两处时，
用户目录胜；同一个目录里出现两次时，先扫到的生效。

代码不会被安装、也不会链到 `~/.local/bin`：一直从原位置读取，`git pull` 立刻生效，
卸载只需清理启用列表与两处生成物。

## 目录

```
<目录名随意>/
├── plugin.conf      必填，身份由里面的 id 决定
├── <id>             实现（文件名就是插件 id，由 bin= 指向，需可执行；.py 实现同理）
├── defaults.conf    可选：本插件的默认配置（系统会与自己的 defaults/default.conf 合并）
├── polybar.ini      可选，放它就等于声明 bar-widget：一个或多个 [module/xxx] 片段
├── bindings.sxhkd   可选，非空就等于声明 bindings：sxhkd 键位片段
├── <名字>.rasi.tpl  可选：模板（变量既可以是主题色，也可以是 local.conf 的字体/圆角）
└── render.conf      可选：本插件的渲染声明，格式同 themes/render.conf，
                   模板列写相对本目录的文件名
```

产物按插件分目录落盘（一个插件可以有多个模板）：
`~/.config/rofi/plugins/<id>/<名字>.rasi`，所以在 rofi 里永远不会和别人的名字撞上。

`render.conf` 是插件自己的产物注册表：加一个产物只改插件目录，核心的
`themes/render.conf` 与 `bin/omakase` 都不用动。

## plugin.conf

字段逐个的作用与约束见 [`DESIGN.md` 第二节](DESIGN.md#二pluginconf)；这里只列形状：

```
id=bluetooth            身份（目录名随意）
name=蓝牙                人类可读名
description=…           一句话说明
bin=<id>                专属实现（插件目录内的可执行文件）
requires=bluetoothctl   外部命令依赖，`a|b` 表示任一即可
menu_label=蓝牙          写了就进 omakase menu（= 声明 menu）
alias=shot              旧命令名
```

槽位不靠字段声明：有 `polybar.ini` 就是 bar-widget，`bindings.sxhkd` 非空就是 bindings。

## 依赖哪份接口

**插件不 source 任何 `lib/`，公共能力全部由 `omakase` 子命令提供**（见
[`DESIGN.md` 第五节](DESIGN.md#五实现层依赖什么)）。契约就是这几条命令：

| 能力 | 命令 |
|---|---|
| 读配置（含本插件 defaults） | `omakase conf <键>...`（一行一个、与参数同序） |
| 通知 | `omakase notify [-e] <文本>` |
| 指示条 | `omakase osd <0-100> <文本>` |
| 写剪贴板 | `omakase clipboard [-t <mime>] <文件|->` |
| 菜单（可选） | 自己调 `rofi -dmenu`；`select_ui` 的 fzf 兜底与 pidfile 互斥只服务 `settings/` |

所有插件都已经不 source 任何 `lib/` 文件。`launcher` 连 `omakase` 都不调，
`calendar` 纯标准库；其余插件只用上面这几条命令。

## 配置

插件自己的配置项放 `defaults.conf`（key=value，注释用 `#`），系统不需要知道它们：

```
# 读默认值的顺序：系统 defaults -> 仓库插件 defaults -> 用户插件 defaults -> local.conf
volume_step=5
```

**`defaults.conf` 是默认值的唯一来源**：插件用 `omakase conf <键>...` 读，命令不接默认值
参数，所以拼错或没声明时只会拿到空 —— `doctor` 会扫插件脚本，报「读了未声明的配置键」。

逗号分隔的值（如 `powermenu_advanced=lock,logout,back`）在加载时已规整：每项去两端空白、
丢空项、再拼回逗号。插件直接切即可：

```bash
IFS=, read -ra items <<< "$(omakase conf powermenu_advanced)"
```

用户仍然只在 `~/.config/omakase/local.conf` 里覆盖，`omakase doctor` 会把它一并列出
（标记 `*`）。数字类的键由 doctor 通用校验（默认值是数字就当数值键），枚举与取值范围的
校验留在插件自己手里（比如 powermenu 对 `powermenu_advanced` 里的未知项会在运行时提示）。

## 命令

```
omakase plugin list                 列出发现的插件与状态（bundled / enabled / disabled / blocked）
omakase plugin info <id>            展开一个插件的字段与缺失依赖
omakase plugin enable <id>          校验 → 写入启用列表 → 重建生成物 → 重载
omakase plugin disable <id>         从启用列表移除 → 重建生成物 → 重载
omakase plugin run <id> [参数…]     执行插件实现（未启用或缺依赖时报错，不静默）
omakase plugin paths <文件名>       每个插件目录里该文件的 "id\t路径"（安装器用）
omakase <id> / <alias>              直接执行：先找同名插件 id，再找 alias
```

## 第一方与第三方分开装配

第一方插件随仓库走、内容不会变，装配是**静态**的，不经过任何生成：

- `bar-widget`：`plugins/polybar.ini`（手工维护的清单）里用一行 `include-file` 指向插件的
  `polybar.ini`。使用者只在自己的 polybar 配置里引用这份清单，所以增减插件不用改自己的配置
- `bindings`：`./setup` 把插件的 `bindings.sxhkd` 逐个链到
  `~/.config/sxhkd/conf.d/omakase-plugin-<id>.sxhkd`
- `menu`：`omakase menu` 直接从插件目录读 `menu_label`

代价是**第一方插件不能单独停用**（没有生成物可摘）：不想用它，就从自己的键位与 bar
布局里去掉对应项；缺依赖时状态为 `blocked`，`omakase plugin run` 会明确报错。

第三方插件的装配是动态的，启用状态记在 `~/.config/omakase/plugins.conf`
（一行 `enabled=a b`，只含第三方）。由它生成：

- `~/.config/omakase/polybar/plugins.ini` —— 启用的**第三方**插件的 `polybar.ini` 拼接（可为空）
- `~/.config/omakase/hooks/plugins.sxhkd` —— 启用的**第三方**插件的 `bindings.sxhkd` 拼接（可为空）

两个文件由 `./setup` 创建、`omakase plugin enable/disable` 重写，`polybar` 与 `sxhkd`
通过仓库里的静态文件与 `conf.d` 引用它们。**不要手改**，内容会被覆盖；也不要删，
`polybar` 依赖 `include-file` 的目标存在。

写入是事务性的：两个产物先写 `.new`，全部成功才替换，失败保留旧文件。

## 校验

`enable` 前会检查：id 合法且未占用保留前缀、必填字段齐全、`polybar.ini` 里至少有一个
`[module/...]`、`bin` 在插件目录内且可执行、目录内没有符号链接。缺依赖不算非法，
只是状态为 `blocked`，`enable` 会拒绝并告诉你缺什么。

第一方不需要启用；第三方启用后才有生成物里的段落。
