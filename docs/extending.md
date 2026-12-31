# 扩展

相邻的实现就是约定：照着放比读文档可靠。

## 加主题

一个主题 = `themes/<名字>/colors.toml`（只写真色值，派生色由渲染引擎 `themes/render.py` 算）+ 可选的 `preview.jpg`。
放两处之一：

| 想做什么 | 放哪 |
|---|---|
| 贡献给仓库 | `themes/<名字>/` |
| 自己用 | `~/.config/omakase/themes/<名字>/` |

两处同名时**用户目录整只覆盖**仓库那份（不合并键），`omakase ui-theme --list` 只列一次。
用户目录的 `themes/templates/` 可覆盖 `menu/templates/` 下的菜单模板；插件模板由用户插件覆盖。

覆盖时 `colors.toml` 要写全模板用到的键（照抄一份仓库主题最稳）：少键的后果是渲染直接失败，
报「引用了未定义的变量」，而不是悄悄少一行颜色。`preview.jpg` 是例外 —— 用户主题没铺时
`omakase ui-theme --preview` 会回落到仓库同名主题的预览图。

新产物（换模板 / 加一个应用）不在这里做：官方模板在 `plugins/theme-templates/`，菜单自己的 rofi 模板在
`menu/templates/`（声明在 `menu/render.conf`，模板路径相对 `menu/`）；若某个应用单独提供模板，写进对应插件的
`render.conf`（`plugins/<id>/render.conf`，模板相对插件目录）即可。
只想换一份菜单模板、不想动仓库时，把它放进 `~/.config/omakase/themes/templates/` 下同名路径即可覆盖（相对 `menu/templates/` 的路径）。

## 加开关

开关是插件的一个面：`plugins/<id>/` 放 `plugin.conf`（`id`/`name` 必填）+ 可执行的 `toggle`，
`omakase plugin toggle` 自动发现。

```
toggle requires          # 依赖，空格分隔，a|b 择一；空 = 无额外依赖；末尾加 @status 表示支持 toggle status
toggle status            # requires 声明 @status 时：打印真实状态 0|1，读不到返回非 0
toggle <0|1> [settle]    # 置状态，退出 0 = 已生效
```

`status` 给硬件开关用：`requires` 声明 `@status` 后，`plugin menu --toggles` 会在后台异步执行一次 `toggle status`（超时默认 2 秒，`TOGGLE_STATUS_TIMEOUT` 可调），
成功后原子回写 `.toggle`（下一次列表生效）；同一开关默认 300 秒内不重复同步（`TOGGLE_SYNC_SECONDS` 可调）。
doctor 不受该间隔限制，会同步查询真实状态以保证诊断准确。
翻转按当前 `.toggle` 取反，不查询硬件；菜单点击按用户看到的状态取反值。
依赖与「后端在不在跑」的探测都写在这里，引擎不猜。状态存 `$XDG_STATE_HOME/omakase/plugins/<id>.toggle`，
默认关；脚本返回 0 才落盘。`settle` 是登录时的批量重放（组件可能还没起，失败忽略）；交互时失败必须报。

一个插件可以只有 `toggle`（`touchpad` 就是），也可以同时有 `bin` 干活、`toggle` 管开关。

后台进程型的开关直接复用 `omakase sys-process start|stop [--settle] [--match <regex>] -- <命令> [参数...]`：
`toggle` 只需要保留 `requires` 与 `0/1` 分支，不必再写 `setsid` / `pgrep` / `pkill` 的等待重试；
默认按命令名精确匹配，`--match` 按完整命令行正则匹配（如解释器跑的脚本）；已在运行/没在运行算成功。

## 加配置项（menu 的「系统」页）

只在用户真正会换的后端/外观选项上做，不把每个数值键都塞进菜单：

1. 在 `defaults/default.conf` 或插件 `defaults.conf` 声明默认值（`omakase config set` 只接受已声明键；值等于默认值时删掉对应的 local.conf 行，也可用 `omakase config reset <键>`）。
2. 简单枚举项的候选值由对应系统能力 `sys_<能力>_backend resolve --choices` 提供，统一通过 `omakase sys-backend` 读取与设置（不再在 API 命令上加 `--choices`）：`omakase sys-backend --list [后端]` 列出可用后端/当前值或某后端选项（含 `auto（当前：<解析值>）`），`omakase sys-backend --set <后端> <值|auto>` 经 `resolve` 轻检查后写配置或恢复默认；详细探查只走 `doctor <能力>`（组件提供 `sys_<component>_backend_doctor` 输出 `check` 行，一次检查全部候选后端）。需要选择器协议/样张/重渲染的独立能力（如字体）做成 `omakase ui-*`。
3. 在 `lib/sys/capabilities.conf` 声明能力组件/标签/配置键，`component` 同时作为 `omakase sys-backend` 的子命令名与 `sys_<component>_backend_*` 函数前缀；由 `menu/menu-backends.sh` 自动生成系统页「后端」子菜单；单个后端选择页调 `omakase sys-backend`，不再向 `menu/layout.sh` 手写每个后端项。

已接入：`ui_font_family`（首页「界面字体」，`omakase ui-font` 默认 scope）、`notify_backend` / `screenshot_backend` / `locker_backend` / `screensaver_backend` / `wallpaper_backend` / `volume_backend` / `brightness_backend`（统一在 `omakase sys-backend`）。

## 加命令

| 谁来调 | 实现 | 命令名 |
|---|---|---|
| 系统能力（无公开 API） | `lib/sys/<名字>.sh`（或单文件 `.py`，CLI 解析可留在该模块） | `sys-<名字>` |
| 人、菜单、插件公开入口 | `lib/api/<名字>.sh`（后端探测/动作在 `lib/sys/<名字>.sh`；`*_cli` 在 api，旧的插件 alias 可接管则加薄封装，不另开 `sys-*`） | 无前缀 |
| 人手动操作界面 | `lib/ui-<名字>.sh` | `ui-<名字>` |

参数走 `lib/core/args.sh`；在 `bin/omakase` 的注册表里加一行：本进程函数用 `args.add_subcommand`，
实现来自别的模块用 `args.add_subcommand_from`，独立命令用 `args.add_subcommand_exec`。
多后端把探测与回落写在实现里，调用方只看到一个函数；读配置用 `omakase_conf`。

## 声明依赖

系统能力（`lib/sys/`）的依赖由组件代码自己检查，并通过 `sys_<component>_backend_doctor`（经 `sys_backend_call <component> doctor`）遍历候选后端调用内部 `_<component>_backend_doctor <后端>` 输出 `check` 行供探查（内部函数复用组件已有的 `_available` / `_usable`）；能力级可用性走 `..._backend_available`。
`lib/requires.sh` 与 `lib/requires.conf` 已删除，不再维护集中依赖清单；必要信息直接写在相应代码里。
插件级依赖写 `plugin.conf` 的 `requires`，开关运行时依赖写 `toggle requires`（前者的每组都要被后者等价覆盖，见 [plugins/README.md](../plugins/README.md)）；
渲染目标写 `render.conf`；壁纸预设由 `lib/sys/wallpaper.sh` 的 `WALLPAPER_PRESET_SPECS` 声明。
`ui-font` 的 fontconfig / ImageMagick 样张依赖分别由 `lib/sys/font.sh`、`lib/sys/imagemagick.sh` 提供。

只声明「组件专有、可能缺、缺了会坏或需要 doctor 报出来」的依赖；coreutils / util-linux / procps 等系统工具与 libX11 是基线，不要重复写；
运行时已有降级且不需要 doctor 报告的（如 sys/screenshot 的外部工具）也不要再声明。

## 加常驻服务

`services/<名字>/` 只放 unit，叫 `omakase-<名字>.{service,timer}`；命令面注册成 `sys-<名字>`，
实现在 `lib/sys/<名字>.sh` 或 `lib/sys/<名字>.py`（独立进程，如屏保服务）。

## 写插件

规则和模板见 [lib/plugin/DESIGN.md](../lib/plugin/DESIGN.md) 与 [plugins/README.md](../plugins/README.md)。

## 自检

改完跑 `uv run pytest`（沙盒、覆盖率、性能护栏见 [tests/README.md](../tests/README.md)），
想确认真实环境下的接线再跑 `omakase doctor`。
