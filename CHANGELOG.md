# 变更记录

本项目遵循 [语义化版本](https://semver.org/lang/zh-CN/)：破坏兼容的配置键/生成物路径变更会升主版本，
新增能力升次版本，修 bug 升修订号。迁移方式见各条目下的「升级」提示。

## 0.3.2 - 2026-12-14

开发工具链统一到 uv + pre-commit；命令面与产品行为不变。

**升级须知**
- `VERSION` 文件删除，产品版本只有 `pyproject.toml` 的 `[project].version` 一处。
  自己脚本里读过 `$OMAKASE_HOME/VERSION` 的改成读 `omakase -v`。

**修复**
- `themes/templates/rxvt.tpl` 缺末尾换行，生成的 `~/.Xresources` 末行会和后续内容粘在一起。
- `defaults/omakase.sxhkd` 末尾多余的空行。

**维护**
- 开发环境只由 `pyproject.toml` + `uv.lock` 定义；检查与格式化只有 `.pre-commit-config.yaml`
  一处（ruff / shfmt / shellcheck + 文件卫生）。`ruff.toml`、`tests/pytest.ini`、
  `tests/requirements-dev.txt` 删除。
- 测试入口回到工具本身：`uv run pytest`；覆盖率用 `uv run pytest --product-cov -n0`，一条命令
  同时出 python 子进程与 bash 行两份报告。上一版的 `tests/run` 与 `tests/support/{lint,format,cov}.sh`
  全部删除。
- 新增 `pytest-randomly`（用例顺序默认打乱）与 `hypothesis` 属性测试（覆盖 5 个模块）。

## 0.3.1 - 2026-12-14

**破坏性变更（升级须知）**
- `omakase menu <页名>` 只认 ASCII 页名（现在是子命令：`omakase menu theme` / `menu keys`）。
  以前能用中文标签（`omakase menu 主题`），现在会报「不接受位置参数」；自定义 sxhkd / polybar
  绑定里写了中文标签的，改成 ASCII 页名。
- 空页（如插件页没有任何 `menu_label`）现在退出 **2**（语义是「无事可做」），以前是 1。
  脚本里按 1 判断这个分支的要改。

## 0.3.0 - 2026-12-14

配置与外观分层收尾：默认配置只留用户真正该调的项，界面外观由模板统一渲染；
菜单定为两级，链路开销降到只剩固定启动成本。

壁纸后端从 `bin/dwall`（GPL-3.0 fork）改为内置实现 + 可配置命令。

**破坏性变更（升级须知）**
- `bin/dwall` 删除；`wallpaper_command` 不再是二进制路径，改成 `@feh` 这类预设或完整命令
  （`{img}` 占位）。旧值请改掉，否则每小时刷新会失败。
- `omakase sys-wall-refresh` → `omakase ui-wallpaper --refresh`。
- rofi 生成物改名：`rofi/colors.rasi` → `rofi/omakase-base.rasi`（现在也带 ←/→ 键位）、
  `rofi/omakase-settings.rasi` → `rofi/omakase-menu.rasi`。重跑 `omakase-setup` 会重新
  渲染新文件，旧文件要手动删；你自己的 rasi 主题里若写了 `@import "colors"` 或
  `@import "base"`，改成 `@import "omakase-base"` —— 找不到时 rofi 不报错，只是不加载颜色。
- `omakase menu` 的快捷键页不再接受 `--all`（菜单入口本来就传不到它）；
  要看全部键位用 `omakase ui-keys --all`。
- `omakase ui-font` → `omakase ui-terminal-font`（选项不变），`omakase menu` 里的「字体」页
  也随之变成「终端字体」。旧名是「字体」太笼统，与管界面字体的 `ui_font_family` 撞语义；
  终端脚本里调过旧名的要改。
- 菜单分层：第一页只剩「主题 / 壁纸 / 系统 / 关于」，新增「系统」二级页
  （快捷键 / 终端字体 / 插件 / 开关）。「开关」从插件页拆出，成为系统页下的一级条目；
  插件页现在只列带 `menu_label` 的插件。命令行跳页新增 `system` 与 `toggles`，
  旧页名 `keys` / `terminal-font` / `plugins` 仍可直达；旧页名 `font` 已失效（现报「未知页」）。
- 字体相关配置键改名，明确它们只管界面（rofi 弹窗、通知），终端字体不归本项目：
  `font_family` → `ui_font_family`、`font_size` → `ui_font_size`。
  `font_fallback` 拆成两个键：`nerd_font`（界面图标用的 Nerd Font，单值）与
  `mono_font_fallback`（`omakase ui-font` 的终端等宽字体候选链，与界面显示无关）。
  图标字体以前是取 `font_fallback` 第一项，现在独立成 `nerd_font`，没配置就退回 `ui_font_family`。
  `local.conf` 里手写过的旧键要改掉，否则会回落到默认的 `sans 12`。
  另外 `ui_font_size` 现在真的生效了（以前菜单与预览写死 12，只有 launcher/calendar 用它）。
- `wallpaper_dir` 删除：壁纸只读仓库内的 `vendor/dynamic-wallpaper/images`（git submodule）。
- `corner_radius` 从配置项变成常量（`themes/palette.sh` 的 `_RENDER_CORNER_RADIUS=10`）。
  窗口外框的圆角改由 picom 的 `corner-radius` 决定，本项目只保留输入栏/菜单项这类窗口内部元素的圆角；
  dunst 通知的 `corner_radius` / `corners` 也改由本项目渲染，`dunstrc` 里原有的两行可以删了。
  想让整个桌面统一，把 picom 的 `corner-radius` 与这个常量设成同一个值。
- 重跑一次 `omakase-setup`：它会清掉旧的 `~/.local/bin/dwall` 链、按当前桌面写入
  `wallpaper_command`，并更新 systemd unit。
- `omakase ui-popup` → `omakase ui-polybar-popup`，且不再接受 `--side` / `--argv`：
  插件只传 `--width`，位置由它自己按 polybar 的实际位置算。自己写过调用方的要改。
- `omakase toggle <名字>` 下线，改用 `omakase plugin toggle <名字>`（开关现在就是插件槽位）。
  `~/.config/sxhkd/sxhkdrc` 里绑过旧命令的要改。
- 预览截图参数（`capture_output` / `capture_mode` / `capture_rate` / `capture_*_native` /
  `capture_desktop`）从 `defaults/default.conf` 迁到 `themes/capture.conf`。写在 `local.conf`
  里的旧值不再生效，要改写到 `~/.config/omakase/capture.conf`。

**配置**
- 默认键从 20 个收敛到 15 个：`osd_timeout_ms`、`brightness_cache_seconds`、`x_screensaver`、
  `session_watch_grace_minutes` 这四项是实现细节（观感常数、性能调优、必然行为、守护启发式），
  改成代码里的常量；`terminal` 全仓库查证过无功能用途（终端是 sxhkdrc 自己管的事），删除。
- 配置读取改为直接 source（去掉自建 KV 解析），`omakase config` 一次可读多个键。
- 默认配置按「界面与显示 → 通知 → 音量/亮度/截图 → 屏保与熄屏」重排，同类选项归堆。

**界面**
- 界面外观（颜色/字体/圆角）统一由 `themes/templates/` 渲染，各模板不再各写一份。
- 默认字体收进 `base.rasi`，`menu`/`preview` 继承、`viewer` 单独用 `monospace 8`（看文件内容要对齐）。
- `ui_font_size` 真正生效（以前菜单与预览写死 12）。
- 主题可从用户目录加载：`~/.config/omakase/themes/<名字>/` 覆盖仓库同名主题。

**菜单**
- 两级结构：第一页「主题 / 壁纸 / 系统 / 关于」，「系统」下挂「快捷键 / 终端字体 / 插件 / 开关」。
- 空列表统一在 `menu_loop` 里挡住（不再弹空窗口）。
- 选择页进页面时只查一次当前值，切换后直接用选中项更新（每轮省一次子进程）。

**插件**
- 开关成为插件槽位，`dunst-pause` / `polybar-float` 从系统迁成插件。
- 插件 `alias` 改为直接执行，可接管 `notify` / `clipboard` / `screenshot` / `volume` / `brightness` / `power`。
- `omakase plugin paths --all`：列出已启用第三方插件的某文件路径。
- 插件引擎拆成按需加载的子模块，只装不改的路径不再连带扫描所有 `plugin.conf`。

**性能**
- 子命令实现惰性加载：入口只解析参数，真正要用才 source 实现模块。
- 编辑器与主题状态文件按需加载；日志目录延迟到首次落文件才解析。
- `ui-keys` 的 sxhkd 片段批量解析，键位来源一次拿全。
- 第一页不再无条件查插件清单（省 16.7ms）；三个选择页的当前值查询提到循环外（省 14-20ms/轮）。

**修复**
- `powermenu` 高级菜单取消或下标异常时回到上一层，不再直接退出。
- `omakase` 产物只给本用户写：入口设 `umask 022`，不再继承调用者的宽松设置。

## 0.2.0 - 2026-12-09

插件化：桌面能力从系统里拆成 `plugins/<id>/`，系统只负责装配；目录按「功能 / 代码层」重新分层。

**破坏性变更（升级须知）**
- `share/` 拆掉：主题与模板 → `themes/`，默认配置与 sxhkd 钩子 → `defaults/`，依赖清单 → `deps.txt`，
  `dynamic-wallpaper` → `vendor/`；`lib/*.py` → `lib/py/`；`settings/session` → `services/session/session`
- 写过 `include-file = $HOME/.local/share/omakase/share/polybar/modules.ini` 的配置要改成
  `…/omakase/plugins/polybar.ini`；本项目自己装的软链重跑 `./setup` 即可更新，手写的不动

**插件**
- 新增 `plugins/`：launcher / powermenu / calendar / bluetooth / screenshot / volume / brightness，
  每个插件一个目录，`plugin.conf` 声明身份与实现入口
- 槽位由目录内容推断（`polybar.ini` → bar 模块、非空 `bindings.sxhkd` → 键位、`menu_label` → 菜单项），
  不再有 `kinds=` / `bar_module=` 这类会与事实漂移的字段
- `omakase plugin {list,info,enable,disable,run}`；插件只通过
  `omakase conf|notify|osd|clipboard|lock|theme` 与系统交互，不 source 任何 `lib/`
- 配置合并顺序：系统 defaults → 插件 defaults → 用户 `local.conf`

**服务**
- `services/<组>/` 各自持有 unit 与实现：`session` / `sxhkd` / `wallpaper` / `screensaver`

**能力层**
- `lib/` 下按能力分目录，一个能力一个 `api.sh`：`notify` / `osd` / `clipboard` / `lock` / `wallpaper`；
  后端实现就在 `api.sh` 里，将来要换实现才拆 `backends/`
- 调用方走 `omakase` 子命令：`settings/*.sh` 与 `services/session` 不再直调能力函数；
  `lib/bootstrap.sh` 不 source 任何能力；`lib/` 内部的提示一律调 `omakase notify`
- `osd` 键的取值范围只由 `lib/osd/api.sh` 列一次，`doctor` 复用
- 选择界面层单独成 `lib/ui.sh`：`bootstrap.sh` 只留路径/XDG/log/config，常驻进程与会话初始化
  不再连带加载 296 行 rofi/fzf 实现；这些脚本读配置改走 `omakase conf`，`preview.sh` 改成
  `<风格> <图源目录>` 两个入参
- 子命令用法/参数错误统一退出 1；`omakase osd` 现在拒绝 0-100 之外的值

**代码层**
- 新增 `lib/core/import.sh`：`import <模块>` 按 `lib/` 相对路径去重加载（借鉴 bashlet），
  因此删掉 18 处 `_XXX_LOADED` 守卫；模块不再互相 `source` 具体文件名
- 新增 `lib/core/{args,array,usage}.sh`（取自 bashlet）：入口改为声明式子命令表 + 选项解析，
  `omakase <子命令> -h` 打该命令的帮助；选项/参数的文字只写一次，由 `usage.show` 渲染

**新增命令**
- `omakase clipboard [-t <mime>] [文件]`：写剪贴板（不给文件读 stdin，不再用 `-` 表示标准输入），
  后端（现为 xclip）与失败提示都在系统侧

**修复**
- `sxhkd.service` 加 `KillMode=process`：此前默认的 `control-group` 让「重载键位」连带 SIGKILL
  掉从快捷键启动的窗口（终端一重启没了），现在只杀 sxhkd 自己
- 截图「仅复制」模式此前没有截图：`clip -` 读的是脚本自己的 stdin
- `xclip` 的后台进程会继承 stdout，`$(omakase clipboard …)` 因此永久等 EOF
- `omakase conf` 一次可读多个键；逗号列表在加载时规整，读取侧不再各自 trim

## 0.1.1 - 2026-12-07

把 polybar 的三个交互模块收进本项目，并修正几处渲染与配置解析的问题。

**polybar**
- 升为核心依赖。此前只在主题里着色，现在开始菜单、电源、月历三个模块的定义也归本项目：
  `share/polybar/modules.ini`，使用者在自己配置里一行 `include-file` 引入（不拷贝、不过 setup）
- 模块的点击动作走 `omakase popup {launcher,powermenu,calendar}`，路径由 `$OMAKASE_HOME` 现算
- 配置键 27 → 28：新增 `powermenu_advanced`。电源菜单「高级」的项与顺序由它决定
  （默认 `lock,logout,back`）；`win`/`bios` 需要用户自己装好 `reboot2win`/`reboot2bios`，缺了会提示并跳过
- 新增 `OMAKASE_DRY_RUN=1`：电源菜单只打印动作，不真的关机/重启（测试用）

**屏保**
- 「锁定」与外部程序发来的 `org.freedesktop.ScreenSaver.Lock()` 都拉起本项目屏保
  （`omakase screensaver show`）。**只遮屏、不含认证**，任何输入即退出
- `omakase screensaver` 支持 `show` / `stop` / `status` 参数，不带参数仍为常驻（unit 用法不变）

**渲染**
- 模板按应用分子目录（`templates/rofi/`），`render.conf` 的模板列改用相对路径
- rofi 生成物统一 `omakase-` 前缀（`omakase-launcher/powermenu/calendar.rasi`），便于使用者在
  dotfiles 里用一条 `omakase-*` 忽略
- 新增 `{{ font_icon }}` 派生变量（取 `font_fallback` 首项）：界面正文字体不含 Nerd Font 私有区码位，
  用 `font_family` 画图标会得到空白

**修复**
- `omakase_conf_list` 去掉两端空白（`a, b` 可用），且不再对含 `*`/`?` 的值做路径展开
- `font_family` 与 `font_fallback` 都为空时，渲染给出明确错误而不是 `unbound variable`
- 菜单里 `rofi -format i` 返回非法下标时不再崩在 `set -u`
- 电源动作被 polkit 拒绝时给出提示（之前静默）
- 月历：主题缺失、rofi 返回未知状态时明确报错
- `doctor`：检查 polybar 配置里的 `font-2/3/5` 槽位（模块的 `format-font` 依赖它们），
  检查 `powermenu_advanced` 里的 `win`/`bios` 是否有对应命令

**升级**
```bash
cd ~/.local/share/omakase && git pull
./setup                        # 刷新渲染与安装清单
omakase theme <当前主题>        # 生成物带新版本签名
```
在 polybar 的 `include-modules.ini` 里把旧的 date 模块 include 换成：
`include-file = $HOME/.local/share/omakase/share/polybar/modules.ini`

## 0.1.0 - 2026-12-01

首个可用版本。

**渲染**
- 10 套主题（配色集中在 `share/themes/colors/<主题>/colors.toml`），15 个渲染目标
- 渲染到临时文件、校验残留占位符、覆盖前备份为 `*.omakase.bak`、两阶段提交
- 生成物带 `generated by omakase` 标记；卸载只删仍带标记的文件
- 记录渲染签名（`$XDG_STATE_HOME/omakase/render.sig`），模板或版本变化后 `doctor` 会提示重新渲染

**配置**
- `share/defaults/default.conf` 提供 27 个键的默认值，`~/.config/omakase/local.conf` 覆盖
- `doctor` 校验未知键、数字型/枚举型取值、生成物接线

**桌面**
- 壁纸（`bin/dwall` 补丁版 + 定时器）、屏保轮播（可选 D-Bus 抑制）、亮度/音量/OSD/蓝牙/截图/barify
- 后端自适应：音量 `wpctl`→`pactl`→`amixer`，亮度 `ddcutil`→`brightnessctl`→`xbacklight`
- 外接屏亮度走 i2c 组权限，不依赖 sudo

**系统**
- `./setup` 幂等安装：软链 → 启用 unit → 首次渲染（不触发任何重载），清单驱动卸载
- 7 个 systemd user unit（会话、会话看护、壁纸 service/timer、屏保、D-Bus 抑制、sxhkd）
- `omakase doctor` 体检依赖、接线、配置、unit 状态、日志

**维护**
- `tests/run` 单元测试（57 条断言）、`tests/lint` 静态检查基线
- 文档：`background`（定位与边界）、`architecture`、`usage`、`operations`、`extending`、`known-issues`

**升级**
- 从无到有：`git clone` + `git submodule update --init` + `./setup`
