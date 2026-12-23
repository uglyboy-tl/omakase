# 待办

## 架构收口

原则见 [architecture.md](architecture.md)「核心边界」。四层：框架基础设施 / 系统能力 `lib/sys/` / 界面层 / 插件；外围目录 `menu/`、`themes/`、`plugins/`、`services/` 只能通过 `omakase` 或 `lib/core/` 连接其他能力。

- [x] **系统能力层收口**：`lib/sys/` 放纯系统能力（无 sys- 前缀、单脚本不建子目录）；`notify` / `screenshot` / `volume` / `brightness` 的 CLI 在 `lib/api/` 且不再暴露重复的 `sys-*` 子命令；`sys-session` / `sys-sxhkd` 是无公开 API 的系统命令；`locker` 在 `lib/sys/locker.sh`，屏保服务后端与动作在 `lib/sys/screensaver.sh`，兜底服务在 `lib/sys/screensaver_service.py`。
- [x] **统一后端配置与代码化依赖**：`omakase sys-backend` 统一列后端/候选/设置/重置；sys 组件协议收口为 `resolve [--choices] [value]`（轻运行时）与 `doctor`（重诊断，输出 `check`/`dep` 行）；删除 `lib/sys/*.requires.conf`，doctor deps 收集 `dep` 行、config 收集 `check` 行，API 命令移除 `--choices`；`volume_backend` / `brightness_backend` 也接入同一选择与校验流程。

- [x] **壁纸拆层**：后端在 `lib/sys/wallpaper.sh`（`wallpaper_backend` / 预设 / 单图投递，无状态，无 CLI）；
      `ui-wallpaper` 管动态风格、状态、预览、小时选图与 timer，单图投递走 `--set-image <图片>`；
      屏保不再调用壁纸接口，只读 `screensaver_dir`，留空黑屏；动态图集 submodule 可跳过。
- [x] **stay-awake 状态收进核心**：`power screensaver --stay-awake on|off|restore` 维护状态与 cookie；
      `plugins/stay-awake/toggle` 只转调开关动作；`omakase-screensaver.service` 的 `ExecStartPost`
      直接调核心 `restore`，不再引用插件 id。
- [x] **插件出口收紧**：`plugin toggle --apply-all` 只重放第一方或已启用插件（disabled 用户插件的
      残留 `.toggle=1` 不进入登录生命周期）；删除已无调用的 `plugin toggle --apply <id>` 单开关重放接口。
- **已定边界**：
  - `wallpaper` / `font` / `theme` / `screensaver` / `notify` / `volume` / `brightness` / `screenshot` /
    `power` 属于核心内置功能，不强行插件化；壁纸适配器依赖全是 `note`，屏保重依赖已在自己的
    `doctor` dep 行输出。
  - 不开放插件 session/screensaver hook；session 只保留既有插件 `toggle` 状态重放（受显式开关控制），
    screensaver 不再调用插件实现。
  - `vendor/dynamic-wallpaper` 的 152MB 是数据体积问题，不是插件化理由；是否改为可选图集另行评估。
- [x] **外围目录依赖收口**：硬规则见 [architecture.md](architecture.md)「依赖方向」。
  - [x] `menu/` 收口：`about` 调 `omakase about`；预览/ANSI 转换留在 `menu/python/`；查看器统一走 `menu/ui.sh::ui_show`，颜色查询调 `omakase ui-theme --colors-file`；插件归属查询收进插件层；日志重定向改用 `lib/core` 原语
  - [x] `themes/` 收口：只保留主题数据与 `themes/render.py`；渲染/签名/输出路径逻辑收进 `lib/theme/engine.sh`；模板归 `plugins/theme-templates/` 与 `menu/templates/`
  - [x] `plugins/*`、`services/*` 未发现直接引用 `lib/` 或其他层实现、数据文件
  - [x] 补契约测试扫描外围目录：`tests/unit/test_repo_data.py` 覆盖 `menu/`、`plugins/`、`services/`、`themes/`
- [x] **requires 描述文件清理**：删除 `lib/requires.sh`、`lib/requires.conf` 与文件型 `*.requires.conf`；必要依赖信息直接写在对应代码里；`ui-font` 的 fontconfig / ImageMagick 依赖分别由 `lib/sys/font.sh`、`lib/sys/imagemagick.sh` 提供；系统能力继续由各自 `doctor` check 行输出，插件/开关/渲染声明不变。
- [x] **`xprop` 依赖判定**：`sys/session` 为硬依赖（检查并在 doctor 报出），screensaver 全屏检测与 night-light 等 WM 为软降级，依赖信息直接写在各自代码里；不再维护集中依赖清单或单独建系统级条目。
- [x] **主题适配组件化**：第三方应用渲染声明与模板收进 `plugins/theme-templates/`（`render.conf` + `templates/`）；菜单 rofi 模板归 `menu/templates/` + `menu/render.conf`；`themes/` 只留主题数据与 `render.py`。
- [x] **`ui-theme` 切换延迟优化**：删除 `themes/cli` 子进程与 `plugin theme` manifest 协议；`lib/theme/engine.sh` 在同进程解析 `menu/render.conf` + active 插件 `render.conf`，解析时缓存目标/模板/输出路径；签名改为单次 `cat + cksum`，并用 `python3 -S`；同名路径通过 `REPLY` 取签名，不再因命令替换重复装载目标，也延迟加载 `api/notify`。当前约 full 5.9x / same 2.9x（见 `tests/perf/budgets.txt`）；旧 FIFO manifest 预取方案随 manifest 删除作废。
- 暂不做：通用 session/screensaver hook、wallpaper/font/screensaver 插件化、第一方插件停用接口（已删除）。

## 架构边界清理

- [x] **`sys-session` 归属**：session 是内部 `sys-*` 命令而非公开 API，编排与 CLI 保留在 `lib/sys/session.sh`（沿用 sys-session 内部例外）。
- [x] **收口 plugin 装配重载**：`lib/plugin/assemble.sh` 不再直接调 `polybar-msg` 和 `systemctl restart omakase-sxhkd`；sxhkd 改调 `sys_sxhkd_restart`，polybar 增加很小的 `lib/sys/polybar.sh`（`available` / `reload`）。
- [ ] **收口 menu 预览工具**：`menu/python/image_cache.py` 的 ImageMagick 改走 `lib/sys/imagemagick` 的公开命令入口（或明确列为 menu 预览例外）；`image_preview.py` 的 `tmux` / `file` 归入 menu 预览适配器并写进架构文档。
- [ ] **补架构边界测试**：扫描 `lib/sys/*.sh` 的 import 白名单（只允许 `core/`、`config/`、`sys/`），并检查非例外层新增的直接外部命令调用。
- [ ] **逐步收薄 `lib/sys/` 里的 CLI 壳**：`backend.sh` / `process.sh` / `session.sh` / `sxhkd.sh` 的 CLI 入口后续视情况移到 `lib/api/` 或独立入口，保留纯能力函数。

## setup 优化

- [ ] `bin/omakase-setup`（565 行）把探测 / 软链 / unit / 清单 / 主题 / 卸载全塞在一个文件里，
      又因为「改系统状态」既不进 bash 覆盖率、也没有任何自动化守着。方向：把「只算不做」的部分
      （要建的软链、要载入的 unit、要备份的文件、清单行）变成可断言的计划输出——`--dry-run` 打印
      `动作<TAB>路径`（或加 `--plan`），contract 层就能在沙盒里断言计划而不碰系统；`run()` 本来就
      是 dry-run 与真实执行共用的那一处，改它两边同时受益。
- [ ] `running_wm` / `detect_wallpaper_backend` 是纯读取（`xprop` + 环境变量），可用 stub 单测。
- [ ] **依赖审计（后续）**：doctor / setup 后续完整梳理时再评估核心依赖检查（哪些仍需运行时自动检查、哪些只作为系统级前提）。

## 功能缺口（参考 omarchy 的菜单，按「X11 通用 / 我们的分层能不能落」筛过）

- [ ] 日常操作缺口：
  - [ ] 剪贴板历史：X11 上要个常驻记录（如 clipmenu/clipmenud 或自写），菜单选一条写回剪贴板（用 xclip）；
        omarchy 的 Trigger > Clipboard History
  - [ ] 显示管理页：xrandr 列输出、开关、镜像、主屏（我们现在只拿 xrandr 给弹窗定位；
        omarchy 的 Hardware 里的笔记本屏/镜像开关）
  - [x] 蓝牙 / 无线网络插件开关：`bluetoothctl power on/off` / `nmcli radio wifi on/off`；依赖同插件，缺依赖不出现在「开关」页
- 明确不搬：系统包的安装/卸载、包渠道与内核、Secure Boot/TPM/快照回滚/重置（系统层，不碰；
  用户级二进制小工具另见「小工具安装」）；
  Hyprland 专属的工作区布局/动画/gaps/圆角/透明度/dock/bar 位置（bar 是默认实现，配置归用户）；
  AI/agent/本地模型/听写；硬件机型补丁与 dGPU 切换
- [x] 「关于」页：`fastfetch` 独立为 `plugins/fastfetch`（`alias=about`，缺依赖自动回退到内置系统信息）；`lib/api/about.sh` 只输出终端信息，`menu/menu-about.sh` 通过 `ui_show` 展示 `omakase about`。

## menu 优化

- [ ] `menu-plugins.sh` / `menu-toggles.sh` 都在做「按 index 反查 id」：等第三个列表页出现时抽个
      `page_rows` 辅助（目前两页显示格式不同，还没抽）
- [x] 插件菜单查询收口：`plugin toggle --list` 移到 `plugin menu --toggles`，`plugin toggle` 只保留开关动作与 `--apply-all`；`plugin menu` 参数收为 `--page <页>` / `--unplaced` / `--toggles`，`--has-unplaced` 合并进 `--unplaced`（首页用输出是否为空判断可见性）。
- [x] 复核 `ui-theme --colors`：确认它用于查看器取当前主题 `colors.toml` 路径；已改名 `--colors-file`，
      名称明确为文件查询，保留 `-C` 简写。
- [ ] 查看器颜色依赖：rofi 查看器目前经 `menu/ui.sh::_ui_colors_file` 调用 `omakase ui-theme --colors-file`
      取当前主题 `colors.toml`，再传给 `ansi_to_pango.py`；fzf 查看器已不依赖 `colors.toml`（颜色交给终端主题）。
      后续可评估把 `--colors-file` 查询从 rofi 适配器上移到 `ui_show` 注入，或统一收口查看器颜色接口。
- [ ] 插件弹窗菜单与 rofi 解耦：插件中直接弹 rofi 的菜单（如 calendar / launcher / powermenu /
      wifi / bluetooth / audio-output / default-apps 等）后续评估改为经 `omakase menu --gui` 或统一
      界面接口调用，让功能与具体展示后端解耦。
- [ ] `lib/ui-polybar-popup.sh` 与 rofi 解耦：它目前直接启动 rofi 处理弹窗定位，后续与插件弹窗一起
      评估统一的界面调用入口与后端适配方式。
- [ ] **`ui-polybar-popup` 改造成 `sys/polybar-popup`**：当前直接调用 `bspc`/`xdotool`/`xrandr` 采集几何并 exec `rofi`；弹窗定位语义较特殊，先记录，后续单独讨论统一界面入口后再迁移。
- [ ] menu 页面结构复用：toggles / backends / plugins 的「列表 → 按 index 回查 → 执行动作」结构相似，
      后续评估统一页面模型或公共 helper。
- [x] 主题/壁纸页与 keys 结构复核：theme / wallpaper / interface-font / terminal-font 已统一走 `page_pick`；keys 页是执行选中命令而非设置值，保留 `ui_select` 专用分支，不强行统一。

## 小工具安装（binup）

- [ ] 定位：只补「用户级二进制」小工具（本机已有 `binup`：远端包目录、`search` / `add` / `install` /
      `upgrade` / `update` / `list`、按包启停）。**系统包（apt/pacman/AUR）明确不管**：不调包管理器、
      不 sudo、不写系统目录。README 的硬约束措辞跟着改成「不装系统软件；用户级小工具可用 binup 补」
- [ ] 落点二选一待定：
  - [ ] 插件 `binup`（`menu_label=工具`，可加 alias）：菜单里 search → install、update、list；
        `requires=binup`，缺 binup 时整项不出现——最省事，符合插件规则
  - [ ] 或系统侧 `omakase tools ...`：如果「某工具装没装」要当 doctor 与功能缺口（剪贴板历史等）的前置检查，
        就该进系统侧
- [ ] 与现有两处的关系：
  - [ ] 依赖声明仍只探测不装，但可标「可由 binup 装」，doctor 的缺项一起给这条建议
  - [ ] `omakase-setup --uninstall` 不清理 binup 装的工具（属于用户自己的用户级目录），只提示一句
- [ ] 第一批候选（「功能缺口」里需要外部命令的）：剪贴板历史（clipmenu / greenclip）、夜间色温
      （gammastep / redshift），以包目录里实际有的为准

## 测试体系

- [ ] bash 行覆盖率仍偏低（约 58.4%）：低于 40% 的插件（`audio-output` / `default-apps` / `wifi` 等）
      尚未补齐，`plugins/` 46.8%、`menu/` 62.7%；决定是补用例还是接受插件装配分支不测
- [ ] 真 D-Bus / GLib 会话集成不自动化：`lib/sys/screensaver_service.py` 主循环与 D-Bus 适配层目前只用假模块
      测接线；真实会话（ScreenSaver 服务、Inhibit/UnInhibit、PrepareForSleep）仍靠人工
- [ ] 端到端 `setup → 渲染 → doctor → uninstall` 没有自动化（见 `docs/known-issues.md`）；
      `bin/omakase-setup` 因改系统状态仍只靠 `--dry-run` 人工过
- [ ] 环境相关用例（`-m env`）依赖真实 X11 / 硬件 / 已装依赖，默认不跑；改动涉及真实后端时要人工补跑
- [ ] 常驻空闲护栏的边界：`tests/perf/test_idle_daemons.py` 依赖 `/tmp/.X11-unix` 可写，无 X socket 目录会
      skip；屏保只锁空闲 tick 零 fork，不测真实 GLib 主循环唤醒次数；perf 只覆盖 `budgets.txt` 里的命令
- [ ] 测试隔离加固：曾因单测构造真实 `Saver` 触发真实 `feh --fullscreen` 抢占屏幕；目前靠约定在各用例
      stub `shutil.which` / `xset` / `subprocess`，尚缺统一的安全显示 fixture 或禁止真实 `$DISPLAY` 的护栏
- [ ] `tests/unit/test_screensaver_service.py` 的 pyright 动态导入告警（`image_preview` 等）未清；
      它不在 pre-commit 链路里
