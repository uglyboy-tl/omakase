# 插件设计

插件 = **一份声明** + 若干**静态文件** + 可选的**专属实现**。
核心一句：**装配由系统做，插件只提供配置和自己独有的那段逻辑。**

## 一、什么时候该写成插件

反过来问更清楚：**这段东西属于系统能力吗？**

| 判据 | 系统(`lib/`) | 插件(`plugins/`) |
|---|---|---|
| 有交互界面（选择器、菜单循环） | 否 | 是 |
| 每个人都需要的桌面基础功能 | 是 | 否 |
| 别的部件会调它（可被组合） | 是 | 否 |

按这三条，`notify` / `osd` / `screenshot` / `volume` / `brightness` 都在系统侧
（无界面、人人要、或被别的能力复用）；`bluetooth`（有 rofi 菜单）、`launcher` / `powermenu` /
`calendar`（本身就是一整套界面）在插件侧。

判据不成立时别急着做成插件：**把逻辑放进插件不会让它更解耦，只会让它更难被复用。**

## 二、插件不做什么

| 不要 | 因为 |
|---|---|
| source `lib/` 下任何文件 | 那是系统内部实现。需要能力就调 `omakase` 子命令 |
| 自己读 `local.conf` | 配置合并顺序由系统负责 |
| 自己写 bar 的 `include-file`、自己往 `conf.d` 塞键位 | 装配路径是系统与使用者之间的事 |
| 在 `plugin.conf` 里写状态 | 它是**静态声明**；启用状态只记在系统那一个文件里 |
| 重复检查系统已保证的事 | 见第六节 |

## 三、`alias`：插件对外唯一的命令入口

`alias=<词>`（空格分隔可写多个）让使用者能敲 `omakase <词>`。插件目录不在 `PATH` 里、
`id` 也不占命令名，这是唯一的暴露方式。

命令名归谁，只有一条规则：**先看系统，再看插件**。

| 词是 | 谁执行 |
|---|---|
| `menu` / `plugin` / `config` / `doctor` / `ui-*` / `sys-*` | 系统，不能被抢 |
| `notify` `screenshot` `volume` `brightness` `power` `about` | 插件可以接管 |
| 系统不认识的词 | 插件 |

留口子的范围窄，是因为子命令带着快捷键、帮助和 `doctor` 检查项——那是系统与使用者
之间的契约。两个插件抢同一个 alias 时先声明者生效，`doctor` 报冲突；缺 `requires` 的插件
不参与抢占，让系统默认实现继续生效。

## 四、五类槽位由目录内容推断

| 槽位 | 触发条件 | 谁负责装配 |
|---|---|---|
| bar 模块 | 有 `polybar.ini` | 系统（第一方静态 include / 第三方拼接） |
| 键位 | `bindings.sxhkd` 非空 | 系统 |
| 菜单项 | `menu_label` 非空 | `omakase menu` 的「插件」页 |
| 主题产物 | `render.conf` | 主题渲染管线 |
| 开关 | `toggle` 可执行 | `plugin toggle` 与菜单的「开关」页 |

具体路径与第一方 / 第三方的差别见 [plugins/README.md](../../plugins/README.md)「装配去哪」。

不写 `kinds=`、不写 `bar_module=`：**文件在就是声明**，不会有"声明了但文件不在"这种不一致。
`bin` 与 `toggle` 都不是必填：只放 `render.conf`（扩充主题产物）和只有 `toggle`（纯开关）的插件都合法。
代价是想留一份样例又不注入做不到 —— 那就别放在插件目录里。

## 五、实现层依赖什么

**`omakase` 有的命令插件都能用**，只要不 source `lib/`；插件间前置依赖用 `depends=id...` 声明（空格分隔）。前置必须可用（存在、活跃、自身 `requires`/`depends` 满足），否则当前插件 `blocked`；不自动启用，也不级联停用。
常用的几个（能力层，后端由系统决定，插件不用管）：

```
omakase config <键>...            读配置（一行一个、与参数同序）
omakase config set <键> <值>     写配置到 local.conf（只写 defaults 已声明的键；默认值会删行）
omakase notify [-e] <文本>        通知
omakase notify --osd <0-100> <文本>  指示条
omakase menu viewer [--gui|--tui] [--prompt <提示>] [--font-size <字号>] -- <命令> [参数...]  只读查看器（ANSI 自动转主题色）
omakase popup <theme.rasi> [width_px] -- <rofi 参数...>  直接弹 rofi（第一方 popup 插件提供，要求 xdotool；xrandr/bspc 可选降级）：按指针所在 bar 的位置定位，宽度读主题 window 的直接 width: <N>px（可选第二个参数覆盖宽度，用于动态宽度）
omakase sys-process start|stop [--settle] [--match <regex>] -- <命令> [参数...]  后台进程启停（daemon 型开关共用）
omakase power <动作>              电源动作
```

三条约定：

1. **默认值只有 `defaults.conf` 一个来源**，命令不接默认值参数；键没声明就去补 `defaults.conf`。
2. **一次读多个键**，省进程启动：`mapfile -t cfg < <(omakase config a b c)`。
3. **逗号分隔的值已规整**（去空白、丢空项），直接 `IFS=, read -ra` 即可。

`requires` 只写**这个能力专有**的外部命令，且允许择一：`requires=wpctl|pactl|amixer`。
"哪个后端能读出数值"这类**功能探测留在插件里** —— 装了但没 sink、装了但没 i2c 权限，
只有插件自己知道怎么验。

`requires` 必须快速返回：只输出依赖清单，不做探测/网络/设备查询。`omakase` 最多等 0.1s
（`TOGGLE_REQUIRES_TIMEOUT` 可覆盖），超时按实现不合规处理，`doctor` 会报出来。

`plugin.conf` 的 `requires` 是插件级前提，`plugin toggle` 只看 `toggle requires`。有 `toggle`
时前者的每个依赖组都要被 `toggle requires` 的某个等价组覆盖（`a|b` 与 `b|a` 等价；toggle
可另有额外组），否则 `blocked` 的插件仍能开开关。

开关的真实状态查询是可选能力：`toggle requires` 末尾带 `@status` 时，`plugin menu --toggles` 后台调用
`toggle status` 并在成功后回写 `.toggle`；契约见 [docs/extending.md](../../docs/extending.md)「加开关」。

## 六、系统已经保证的事

| 保证 | 依据 |
|---|---|
| `omakase` 在 PATH | 插件只由 `omakase plugin run` 拉起；键位与 bar 里也一直写裸 `omakase` |
| `requires` 里的命令存在 | `plugin_run` 在 exec 前校验，缺了根本不启动 |
| 开关的依赖存在 | `plugin toggle` 开启前问 `toggle requires`，缺了拒绝开启并列出来 |
| 图形会话 | 全部入口都在 X 里 |
| 配置已合并 | 系统 → 插件 → 用户，插件只读自己的键 |
| 通知/指示条后端 | 两个 api 内部处理，插件不管后端 |

## 七、身份与状态

- 身份 = `id`。同 `id` 出现在用户目录与仓库时，**启用后使用用户版实现，停用回落第一方**。
- 覆盖不是默认推荐路径：优先用插件扩展或公开命令；覆盖用于用户在自身场景更换更好的实现，
  不鼓励整体替换原有功能；第一方静态装配和默认值基础保留，覆盖可按自己的实现另给一套静态内容。
- 覆盖后按用户插件管理：要 `plugin enable <id>` 才生效，不是"放了目录就悄悄替换"。
- 状态：`bundled`（第一方，随仓库）/ `enabled` / `disabled` / `blocked`（缺 `requires` 或 `depends`）/
  `unknown`（这个 id 不存在）。
- `enable` 前一定跑校验，不合法就拒绝并逐条说明原因，不会先写状态再失败。

## 八、插件引擎内部边界

`lib/plugin/` 是核心组件，内部按稳定性和依赖方向分层，不按命令数量平分：

- **能力接口**：`alias.sh`（命令接管）、`registry.sh`（目录/字段/启停状态与启用列表写入）、
  `toggle.sh`（开关状态、列表、登录重放与 `toggle requires/status` 协议）可被其他运行时/命令依赖。
- **命令实现**：`validate.sh`、`assemble.sh`、`manage.sh`、`run.sh`、`query.sh`、`list.sh`、`info.sh`
  属于命令实现，不向其他运行时暴露；`cli.sh` 只做子命令注册与按需加载。
- **叶子层**：`deps.sh` 只做依赖组探测，不依赖插件内部其他模块；`registry.sh` / `toggle.sh` / 各命令按需依赖它。
- 函数跟随数据或契约归属：启用列表读写归 `registry.sh`，装配/重载归 `assemble.sh`，enable/disable 归 `manage.sh`，
  `toggle requires/status` 协议归 `toggle.sh`；CLI 参数解析留在 `*_cli`；不建 `common` / `utils` 式杂物模块。
