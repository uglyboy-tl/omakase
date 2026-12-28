# 插件

一个插件 = 一个目录 + 一份 `plugin.conf`，目录里放它自己那点东西。
原则与边界见 [`lib/plugin/DESIGN.md`](../lib/plugin/DESIGN.md)，本文只讲怎么放、怎么用。

第一方插件在 `plugins/`，用户自己的放 `~/.config/omakase/plugins/`，结构一致。
**身份是 `plugin.conf` 里的 `id`**：用户插件目录名可以随意；第一方插件目录名必须等于 `id`（`plugins/<id>/`，
CLI 的 `plugin_find`、静态 include 路径等按 id 定位）。

## 目录

```
<id>/（用户插件目录名可随意）
├── plugin.conf      必填
├── <id>             实现（`bin=` 指向，需可执行；python 同理）
├── defaults.conf    可选：本插件自己的配置默认值
├── polybar.ini      可选：放它就等于声明 bar 模块
├── bindings.sxhkd   可选：非空就等于声明键位片段
├── render.conf      可选：本插件的渲染声明（格式同 menu/render.conf）
├── *.tpl            可选：配合 render.conf 的模板
└── toggle           可选：可执行即是开关（契约见 docs/extending.md）
```

## plugin.conf

```
id=bluetooth            身份（字母数字开头，只含 . _ -）
name=蓝牙                人类可读名
description=…           一句话说明
bin=bluetooth           目录内的实现文件（可选）
requires=bluetoothctl   外部命令，`a|b` 表示任一即可
depends=popup           前置插件 id，空格分隔；不可用则当前插件 blocked
menu_label=蓝牙          写了就进 `omakase menu` 的「插件」页
alias=bt               写了才提供 `omakase bt` 这个命令
```

槽位不靠字段声明：有 `polybar.ini` 就是 bar 模块，`bindings.sxhkd` 非空就是键位，
`menu_label` 非空就是菜单项，有可执行的 `toggle` 就是开关。文件在就是声明，没有第二份配置。

`bin` 与 `toggle` 都不是必填：只放 `render.conf` 或只有 `toggle` 的插件都合法。
`plugin.conf` 的 `requires` 是插件级前提，开关运行只看 `toggle requires`；有 `toggle` 时前者的每组
都要被后者覆盖。`depends` 声明前置插件：前置未安装/未启用/自身 blocked 时当前插件为 `blocked`，
不阻止 `enable`，也不因前置 `disable` 级联停用。

第一方插件直接扫描 `plugins/*/plugin.conf`（不再维护清单）；第一方目录名必须等于 `id`（`plugins/<id>/`），
用户插件目录名随意。用户目录里同 `id` 的插件覆盖第一方：启用时使用用户版实现，停用或未启用时回落第一方版。
覆盖不是默认推荐方式，也不是整体替换：只替换实现入口；第一方的 bar / 键位 / 主题模板等静态装配
和默认值基础仍保留，用户覆盖可按自己的实现另外提供一套静态装配。覆盖启用后插件是否活跃跟随
生效后的状态（缺依赖为 blocked 就按 blocked 处理）；另给的静态装配请避免与第一方重复的模块名、
键位或输出路径，冲突按各子系统加载顺序处理，不做额外仲裁。
第一方菜单插件的页面归属与页内顺序在 `plugins/menu.conf`（`id|父页面` 一行一个，官方声明，
不由插件自己决定）。

## 命令

```
omakase plugin list                 发现的插件与状态
omakase plugin info <id>            字段、槽位、缺失依赖
omakase plugin enable|disable <id>  写入启用列表 → 重建生成物 → 重载
omakase plugin assemble             按启用列表重建 polybar / sxhkd 装配产物
omakase plugin run <id> [参数…]     执行插件实现（未启用或缺依赖会明确报错）
omakase plugin menu [--page <页>|--unplaced|--toggles]  给菜单用的插件数据
                                    --toggles 输出 `id<TAB>名称<TAB>0|1`，缺依赖的不列；声明 @status 时后台同步真实状态到 .toggle
omakase plugin toggle [<id> [0|1]]  开关：翻转 / 设值（缺依赖的开启会被拒）
                                    --apply-all 按 .toggle 状态重放第一方/已启用插件的开关（登录用）
omakase plugin paths <文件名>       第一方插件里该文件的「id<TAB>路径」（安装器用）
omakase <alias>                     alias 里声明的命令
```

## 装配去哪

**第一方**内容固定，装配是静态的，不经过生成：

- bar：`plugins/polybar.ini` 里一行 `include-file` 指向插件的 `polybar.ini`
- 键位：`omakase-setup` 把 `bindings.sxhkd` 链到 `~/.config/sxhkd/conf.d/omakase-plugin-<id>.sxhkd`
- 菜单：`plugins/menu.conf` 声明第一方插件的页面归属与顺序，`menu_label` 仍来自插件自己的 `plugin.conf`

代价是第一方不能单独停用 —— 不想用，就从自己的键位与 bar 布局里去掉对应项。

**第三方**（含启用的用户覆盖同 id 插件，用来追加另一套静态装配；第一方静态内容仍保留）靠生成物装配，
启用状态记在 `~/.config/omakase/plugins.conf`：

- `~/.config/omakase/polybar/plugins.ini` —— 启用者的 `polybar.ini` 拼接
- `~/.config/omakase/hooks/plugins.sxhkd` —— 启用者的 `bindings.sxhkd` 拼接

两个文件由 `omakase-setup` 创建、`plugin enable/disable` 重写，**不要手改**。
写入是事务性的：先写 `.new`，全部成功才替换。

## 主题产物

插件要跟随主题变色时，在 `render.conf` 里声明（`应用|模板|输出|重载|标记`，模板列写相对本目录
的文件名），然后写模板。`omakase ui-theme` 会一并渲染，产物按插件分目录落盘，例如
`~/.config/rofi/plugins/<id>/<名字>.rasi`，不会和别人的名字撞上。

加一个产物只改插件目录，`menu/render.conf` 与 `bin/omakase` 都不用动。

## 配置

插件自己的键写进 `defaults.conf`（`key=value`，`#` 注释），系统不需要知道它们；
读取顺序见 [docs/architecture.md](../docs/architecture.md)。

**`defaults.conf` 是默认值的唯一来源**：实现里用 `omakase config <键>...` 读，命令不接默认值，
所以插件里不要写第二份默认值。第一方 `defaults.conf` 始终作为基础；已启用用户插件的 `defaults.conf`
叠加在其上；未启用的用户插件/覆盖不参与。用户覆盖一律写在 `local.conf`。

## 校验

`enable` 之前会检查：`id` 合法且不撞保留前缀、必填字段齐全、`polybar.ini` 至少有一个
`[module/...]`、`bin` 在插件目录内且可执行、`toggle` 可执行且 `toggle requires` 能跑通、
目录里没有符号链接。

缺 `requires` 或 `depends` 不算非法，只是状态变 `blocked`：菜单/键位不出现，`plugin run` 会说明缺什么；
`enable` 不因缺失依赖被拒，依赖方也不会因前置被 `disable` 而级联停用。
开关同理：缺依赖的不出现在 `plugin menu --toggles` 与菜单「开关」页，`doctor` 会列出缺哪几个。
