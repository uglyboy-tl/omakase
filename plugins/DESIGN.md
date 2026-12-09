# 插件设计

一个插件 = **一份声明**（`plugin.conf`）+ 若干**静态产物**（bar 模块 / 键位片段 / 渲染声明 / 默认配置）
+ 可选的**专属实现**（`bin=`）。

核心原则：**装配由系统完成，插件只提供配置和自己独有的那段逻辑。**

- 插件不决定自己的模块怎么进状态栏、键位怎么进 sxhkd、主题怎么进 rasi —— 这些是系统读声明后做的事。
- 插件不解析配置文件、不发通知、不自己算指示条 —— 这些是系统提供的公共能力。
- 于是插件天然零依赖：纯声明型插件连一行代码都没有；带实现的插件也只需要一个 `omakase` 命令。

## 一、插件的三种形态

| 形态 | 有什么 | 例子 | 依赖 |
|---|---|---|---|
| **纯声明** | 只有 `plugin.conf` + 静态文件 | 状态栏按钮、键位到已有命令、一条渲染声明 | 无 |
| **声明 + 专属实现** | 再加 `bin=`，只做自己独有的逻辑 | 音量后端探测、DDC/CI 调光、蓝牙配对状态机 | `omakase`（取配置 / 通知 / 指示条 / 写剪贴板） |
| **自带全套** | 实现完全独立，自己调外部工具 | `calendar`：纯标准库 python，自己调 rofi | 无（连 `omakase` 都不需要，除了主题路径约定） |

判断标准：**这段逻辑换到别的插件里还成立吗？** 成立就属于系统（别写在插件里）；
不成立（只有这个能力需要）才写进 `bin=`。

## 二、plugin.conf

身份是 `id`，不是目录名 —— 目录可以随便改。`key=value`，`#` 开头是注释，未声明的键会被忽略。

| 字段 | 必填 | 作用 | 谁消费 |
|---|---|---|---|
| `id` | 是 | **身份**。`omakase <id>`、`plugin run <id>`、生成物段落标记、`~/.config/omakase/plugins.conf` 里的名字，全用它。字母数字开头，只含 `. _ -`；不能以 `omakase` 开头（保留前缀） | `plugin_scan` / 所有子命令 |
| `name` | 是 | 人类可读名。`plugin list`、`plugin info`、菜单项标题 | `bin/omakase`、`settings/` |
| `description` | 否 | 一句话说明，`plugin list` 与 `plugin info` 里显示 | `bin/omakase` |
| `bin` | 是 | 专属实现的文件名，**必须在插件目录内**（不能是路径）、必须可执行。`omakase plugin run <id>` 就是 `exec <目录>/<bin> "$@"` | `plugin_run` |
| `requires` | 否 | 外部命令依赖，空格分隔。组内 `a\|b` 表示**任一存在即可**。缺任何一个组 → 状态变 `blocked`（不报错、不显示、`run` 时明确说缺什么） | `plugin_missing_deps` / `doctor` |
| `menu_label` | 否 | 写了就进 `omakase menu`，值是那一项的文字。与内置项或其它插件重名时 `settings` 会警告 | `settings/settings` |
| `alias` | 否 | 空格分隔的旧命令名。`omakase shot` 这类词先找同名插件，再落回这里声明的插件 | `plugin_for_alias` |

### 槽位不写进 plugin.conf，由目录内容推断

| 槽位 | 触发条件 | 装配去向 |
|---|---|---|
| `bar-widget` | 目录里有 `polybar.ini` | 往状态栏注入其中的模块 |
| `bindings` | `bindings.sxhkd` 非空 | 往 sxhkd 注入键位片段 |
| `menu` | `menu_label` 非空 | 在 `omakase menu` 里加一项 |

**声明与事实只有一个来源**：文件在就是声明，不写 `kinds=`，也没有 `bar_module=`。
`polybar.ini` 里想写几个 `[module/...]` 就写几个，系统原样注入（只要求至少有一个）。
这样不会出现「声明了 bar-widget 但文件不在」「bar_module 写错名字」这类不一致。

代价：想留一份 `polybar.ini` 当样例又不注入，做不到 —— 那就别放在插件目录里。

校验规则（`plugin_validate`，`plugin enable` 前必过）：

- `polybar.ini` 里至少有一个 `[module/...]` 段落。
- `defaults.conf` 写了就必须是真 `key=value`（笔误静默失效比报错更难查）。
- `bin` 必须在插件目录内且可执行。
- 目录里不许出现符号链接。

## 三、静态产物

这些都是「配置」，系统读它们做装配：

| 文件 | 何时需要 | 内容 | 装配去向 |
|---|---|---|---|
| `polybar.ini` | 有它就等于声明 `bar-widget` | 一个 `[module/xxx]` 片段。里面可以写 `${colors.xxx}`（主题变量）、`$HOME/...`（按钮点击回调） | 第一方：`plugins/polybar.ini` 里一行 `include-file` 直接引用；第三方：拼进 `~/.config/omakase/polybar/plugins.ini` |
| `bindings.sxhkd` | 非空就等于声明 `bindings` | sxhkd 键位片段，命令一律写 `omakase plugin run <id> [参数]` | 第一方：`setup` 软链到 `~/.config/sxhkd/conf.d/omakase-plugin-<id>.sxhkd`；第三方：拼进 `~/.config/omakase/hooks/plugins.sxhkd` |
| `render.conf` | 有需要主题化的产物 | 每行 `应用\|模板\|输出\|重载\|标记`，模板列写**相对本目录**的文件名；输出相对 `$XDG_CONFIG_HOME` | `omakase theme` 渲染时并入目标列表 |
| `<名字>.rasi.tpl` / `*.tpl` | 配合 `render.conf` | 模板，变量是主题色 + `font_family`/`font_size`/`corner_radius` | 渲染成 `~/.config/rofi/plugins/<id>/<名字>.rasi` 之类 |
| `defaults.conf` | 插件有自己的配置键 | `key=value`，只放这个插件自己的键 | 与系统 defaults 合并，用户只在 `~/.config/omakase/local.conf` 覆盖 |

## 四、插件不该做的事

| 不要 | 因为 |
|---|---|
| source `lib/` 下任何文件 | 那是系统内部实现。装配、配置解析、通知、剪贴板都不属于插件 |
| 自己读 `~/.config/omakase/local.conf` | 配置的合并顺序（系统 defaults → 插件 defaults → 用户覆盖）由系统负责 |
| 自己拼 `rofi -dmenu` 以外的选择界面（调 `select_ui`、指望 fzf 兜底） | 那是 `settings/` 的菜单循环；插件弹自己的窗口、自己处理取消，rofi 本身就是单实例 |
| 自己决定 bar 配置路径、自己写 `include-file` | 装配路径是系统与使用者之间的事，插件只提供 `polybar.ini` |
| 在 `plugin.conf` 里写功能开关 | 启用状态只记在系统那一个文件里；`plugin.conf` 是**静态声明**，不承载状态 |
| 重复检查系统已经保证的东西 | 见下表；重复的防御代码只会藏在错误的地方，还会让插件显得比实际复杂 |

### 系统已经保证的事（插件里不用再检查）

| 保证 | 依据 |
|---|---|
| **`omakase` 在 PATH** | 插件只由 `omakase plugin run` 拉起，父进程就是它；`bindings.sxhkd` 与 `polybar.ini` 里也一直写裸 `omakase` |
| **core 依赖已装**（bash / python3 / rofi / polybar / bspwm / sxhkd / dunst / feh） | `deps.txt` 的 core 分节，`doctor` 负责报告。插件不写 `requires=rofi` 这种重复声明 |
| **`requires` 里的命令一定存在** | `plugin_run` 在 exec 之前校验，缺了根本不启动 |
| **图形会话** | 全部入口都在 X 里：sxhkd 键位、polybar 点击、`omakase menu` |
| **配置已合并** | 系统 defaults → 插件 defaults → 用户覆盖，插件只读自己的键 |
| **通知后端 / 剪贴板后端** | `omakase notify` / `omakase clipboard` 内部处理；`rofi` 自己是单实例，插件不加锁 |
| **主题产物已渲染** | `setup` 与 `omakase theme` 负责；缺了由 `doctor` 的「渲染声明」段报出来，插件不再只查文件在不在 |

`requires` 只写**这个能力专有**的外部命令（`maim`、`bluetoothctl`、`ddcutil|brightnessctl|xbacklight`）；
core 依赖与自己装了才有的可选工具都不要写进来。

### 后端择一（a|b|c）留在插件里

`requires=wpctl|pactl|amixer` 只保证「至少一个已装」，而插件真正要判断的是「**哪个能读出数值**」——
`pactl` 装了但没有 sink、`ddcutil` 装了但没有 i2c 权限，都只有插件自己知道怎么验。
这类**功能探测**留在插件；判定方式是直接跑探针（命令不在时探针自己会失败），
不需要先 `command -v` 再跑一次。

## 五、实现层依赖什么

带 `bin=` 的插件需要四类公共能力，系统以**命令**形式提供，插件不 source 任何东西：

```
omakase conf <键>...              读配置：一行一个、与参数同序（未声明的键输出空行）
omakase notify [-e] <文本>        发通知（后端自适应）
omakase osd <0-100> <文本>        指示条（后端/时长/原位替换由系统决定）
omakase clipboard [-t <mime>] [文件]   写剪贴板（不给文件读 stdin；后端由系统决定）
```

配置的三个约定：

1. **默认值只有一个来源：插件自己的 `defaults.conf`**。命令不接默认值参数，所以插件里不写 `omakase conf volume_step 5` 这种第二份默认值（会与 defaults 漂移）；键没声明就去 `defaults.conf` 里补。
2. **一次可读多个键**，省掉多次进程启动：`omakase conf a b c` → 三行，插件用 `mapfile -t` 接。
3. **逗号分隔的值在加载时就规整好了**（每项去两端空白、丢空项、再拼回逗号），所以插件直接 `IFS=, read -ra` 即可，不用自己 trim。

```bash
mapfile -t cfg < <(omakase conf brightness_step brightness_cache_seconds)
STEP="${cfg[0]}" TTL="${cfg[1]}"
IFS=, read -ra items <<< "$(omakase conf powermenu_advanced)"
```

主题路径不是命令：它就是 `$XDG_CONFIG_HOME/rofi/plugins/<id>/<文件名>.rasi`（同插件目录
`render.conf` 的输出列，手写）。一个插件可以有多个 rasi，所以路径不能用 id 拼。

写进 `bin=` 的只剩「只有这个能力才需要」的逻辑：`wpctl`/`pactl`/`amixer` 三选一、
`ddcutil` 的 VCP 码与缓存、`bluetoothctl` 的状态机、月历栅格。这些都是外部工具编排，
换成别的插件就不成立。

## 六、现状与目标态

| 插件 | 形态 | 现在还依赖 | 目标态 |
|---|---|---|---|
| `volume` | 声明 + 实现 | 已迁移：`omakase conf` + `omakase osd` | 后端探针留下（属于它自己） |
| `brightness` | 声明 + 实现 | 已迁移：`omakase conf`（三键一次）+ `omakase osd` + `omakase notify -e` | 探针留下 |
| `screenshot` | 声明 + 实现 | 已迁移：`omakase conf` / `notify` / `clipboard` | 保持 |
| `bluetooth` | 声明 + 实现 | 已迁移：`omakase conf` + 自己调 `rofi -dmenu`（零共享菜单层） | 保持 |
| `launcher` | 插件（界面单元） | **零** —— 已不 source `lib/` | 保持 |
| `powermenu` | 插件（界面单元） | 已迁移：`omakase conf` + `omakase notify` + `omakase lock` | 动作表属于它自己 |
| `calendar` | 自带全套 | 无 | 保持（它证明了「有实现的插件也能零依赖」） |

`launcher` 与 `powermenu` 里真正通用的部分是 **rofi 菜单约定**与**系统动作**，
那两块应该进 `omakase`（`omakase action <poweroff|reboot|lock|…>`），
而不是把整个插件变成零 `bin`：它们本身就是「一整套界面方案」，这个身份不变。

## 七、身份与状态

- 身份 = `id`；同 id 出现在 `~/.config/omakase/plugins/<目录>` 与 `plugins/<目录>` 时用户目录胜。
- 状态只有五种：`bundled`（第一方，随仓库分发）/ `enabled` / `disabled`（第三方未启用）/
  `blocked`（缺 `requires`）/ `unknown`。
- 第一方不单独启停（没有生成物可摘）；第三方启用状态只记在 `~/.config/omakase/plugins.conf`。
- `enable` 前一定跑一次校验：不合法就拒绝并逐条说明原因，**不会**先写状态再失败。
