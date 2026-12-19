# 扩展

相邻的实现就是约定：照着放比读文档可靠。

## 加主题

一个主题 = `colors/<名字>/colors.toml`（只写真色值，派生色由渲染引擎 `lib/python/render_theme.py` 算）+ 可选的 `preview.jpg`。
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
toggle requires          # 依赖，空格分隔，a|b 择一；空 = 无额外依赖；末尾加 @status 表示支持 toggle status
toggle status            # requires 声明 @status 时：打印真实状态 0|1，读不到返回非 0
toggle <0|1> [settle]    # 置状态，退出 0 = 已生效
```

`status` 给硬件开关用：`requires` 声明 `@status` 后，`plugin toggle --list` 会在后台异步执行一次 `toggle status`（超时默认 2 秒，`TOGGLE_STATUS_TIMEOUT` 可调），
成功后原子回写 `.toggle`（下一次列表生效）；同一开关默认 300 秒内不重复同步（`TOGGLE_SYNC_SECONDS` 可调）。
doctor 不受该间隔限制，会同步查询真实状态以保证诊断准确。
翻转按当前 `.toggle` 取反，不查询硬件；菜单点击按用户看到的状态取反值。
依赖与「后端在不在跑」的探测都写在这里，引擎不猜。状态存 `$XDG_STATE_HOME/omakase/plugins/<id>.toggle`，
默认关；脚本返回 0 才落盘。`settle` 是登录时的批量重放（组件可能还没起，失败忽略）；交互时失败必须报。

一个插件可以只有 `toggle`（`polybar-float` 就是），也可以同时有 `bin` 干活、`toggle` 管开关。

后台进程型的开关直接复用 `omakase process start|stop [--settle] [--match <regex>] -- <命令> [参数...]`：
`toggle` 只需要保留 `requires` 与 `0/1` 分支，不必再写 `setsid` / `pgrep` / `pkill` 的等待重试；
默认按命令名精确匹配，`--match` 按完整命令行正则匹配（如解释器跑的脚本）；已在运行/没在运行算成功。

## 加配置项（menu 的「系统」页）

只在用户真正会换的后端/外观选项上做，不把每个数值键都塞进菜单：

1. 在 `defaults/default.conf` 或插件 `defaults.conf` 声明默认值（`omakase config set` 只接受已声明键；值等于默认值时删掉对应的 local.conf 行，也可用 `omakase config reset <键>`）。
2. 简单枚举项的候选值由对应业务 API 提供，并在该 API 的 `omakase` 命令上加 `--choices` 选项（一行一个候选）：`screenshot --choices` 复用 `screenshot_tool_choices` 并过滤未安装工具，`notify --choices` 复用 `osd_backend_names`，`ui-wallpaper --choices` 按 `ui-wallpaper.requires.conf` 过滤预设，`sys-screensaver --choices` 固定输出 `@none` 与已安装的锁屏预设。写入统一走 `omakase config set <键> <值>`；需要选择器协议/样张/重渲染的独立能力（如字体）做成 `omakase ui-*`。
3. 在 `menu/pages.sh` 的 `MENU_CONFIG_ITEMS` 表里加一行 `页面|配置键|标签|候选命令`（如 `system|screenshot_tool|截图后端|screenshot --choices`），
   对应页面用 `menu_items_add_config <页面>` 展开；分发时调 `omakase <候选命令>`，输出交给通用的 `menu-system-config.sh`。

已接入：`ui_font_family`（首页「界面字体」，`omakase ui-font` 默认 scope）、`screenshot_tool`、`osd`、`locker_command`、`wallpaper_command`。

## 加命令

| 谁来调 | 实现 | 命令名 |
|---|---|---|
| 人、菜单、插件、unit | `lib/api/<名字>/api.sh` 或 `lib/api/<名字>.sh` | 无前缀 |
| 人手动操作 | `lib/ui-<名字>.sh` | `ui-<名字>` |
| 只由 unit 或安装器 | `lib/sys-<名字>.sh` | `sys-<名字>` |

参数走 `lib/core/args.sh`；在 `bin/omakase` 的注册表里加一行：本进程函数用 `args.add_subcommand`，
实现来自别的模块用 `args.add_subcommand_from`，独立命令用 `args.add_subcommand_exec`。
多后端把探测与回落写在实现里，调用方只看到一个函数；读配置用 `omakase_conf`。

## 声明依赖

新增功能需要外部依赖时，在模块旁放描述文件：目录组件 `<dir>/requires.conf`，单文件组件
`<file>.requires.conf`。一行四列：

```
<组件>	<级别>	<检查项>	<说明>
```

级别 `bad` 缺了功能不可启用，`note` 缺了仍可用但降级；检查项 `cmd:命令|备选` / `py:模块` / `lib:库名`。
核心运行时在 `lib/requires.conf`（只允许 `cmd:`，安装器也读这一份）；插件级依赖写 `plugin.conf`
的 `requires`，开关运行时依赖写 `toggle requires`（前者必须是后者的子集，见 [plugins/README.md](../plugins/README.md)）；
渲染目标写 `render.conf`；壁纸预设放 `lib/ui-wallpaper.requires.conf`。

组件里用 `lib/requires.sh` 的 `requires_check_self` 做快速启用判断，结果看
`REQUIRES_MISSING` / `REQUIRES_OPTIONAL_MISSING`，后端顺序在 `REQUIRES_COMMANDS`；
不要在代码里再写一遍命令列表。doctor 会自动收集所有组件并报启用状态，同时静态审计声明与源码是否一致。

只声明「组件专有、可能缺、缺了会坏或需要 doctor 报出来」的依赖：`deps_audit.py` 的 `BASE_COMMANDS`
已把 coreutils / util-linux / procps 等系统工具与 `BASE_LIBS` 的 libX11 当基线，不要重复写；
运行时已有降级且不需要 doctor 报告的（如 api/screenshot 的外部工具）也不要再声明。

## 加常驻服务

`services/<名字>/` 只放 unit，叫 `omakase-<名字>.{service,timer}`；命令面注册成 `sys-<名字>`，
实现在 `lib/sys-<名字>.sh` 或 `lib/sys-<名字>/`（独立进程，如屏保服务的 `service.py`）。

## 写插件

规则和模板见 [plugins/DESIGN.md](../plugins/DESIGN.md) 与 [plugins/README.md](../plugins/README.md)。

## 自检

改完跑 `uv run pytest`（沙盒、覆盖率、性能护栏见 [tests/README.md](../tests/README.md)），
想确认真实环境下的接线再跑 `omakase doctor`。
