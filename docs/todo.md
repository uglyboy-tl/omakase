# 待办

## 架构收口

原则见 [architecture.md](architecture.md)「核心边界」。四层：框架基础设施 / 系统能力 `lib/sys/` / 界面层 / 插件；外围目录 `menu/`、`themes/`、`plugins/`、`services/` 只能通过 `omakase` 或 `lib/core/` 连接其他能力。

- [x] **系统能力层收口**：`lib/sys/` 放纯系统能力（无 sys- 前缀、单脚本不建子目录）；`notify` / `screenshot` / `volume` / `brightness` 的 CLI 在 `lib/api/` 且不再暴露重复的 `sys-*` 子命令；`sys-wallpaper` / `sys-session` / `sys-sxhkd` 是无公开 API 的系统命令；`sys-screensaver` 改为单文件 `lib/sys/screensaver.py`。
- [x] **统一后端配置与代码化依赖**：`omakase backend` 统一列域/候选/设置/重置；sys 组件协议收口为 `resolve [--choices] [value]`（轻运行时）与 `doctor`（重诊断，输出 `check`/`dep` 行）；删除 `lib/sys/*.requires.conf`，doctor deps 收集 `dep` 行、config 收集 `check` 行，API 命令移除 `--choices`；`volume_backend` / `brightness_backend` 也接入同一选择与校验流程。

- [x] **壁纸拆层**：`sys-wallpaper` 为壁纸后端（`wallpaper_backend` / 预设 / 单图投递，无状态）；
      `ui-wallpaper` 管动态风格、状态、预览、小时选图与 timer，只调 `omakase sys-wallpaper <图片>`；
      屏保不再调用壁纸接口，只读 `screensaver_dir`，留空黑屏；动态图集 submodule 可跳过。
- [x] **stay-awake 状态收进核心**：`power screensaver --stay-awake on|off|restore` 维护状态与 cookie；
      `plugins/stay-awake/toggle` 只转调开关动作；`omakase-screensaver.service` 的 `ExecStartPost`
      直接调核心 `restore`，不再引用插件 id。
- [x] **插件出口收紧**：`plugin toggle --apply-all` 只重放第一方或已启用插件（disabled 用户插件的
      残留 `.toggle=1` 不进入登录生命周期）；删除已无调用的 `plugin toggle --apply <id>` 单开关重放接口。
- **已定边界**：
  - `wallpaper` / `font` / `theme` / `screensaver` / `notify` / `volume` / `brightness` / `screenshot` /
    `power` 属于核心内置功能，不强行插件化；壁纸适配器依赖全是 `note`，屏保重依赖已在自己的
    `lib/sys/screensaver.py` 的 `doctor` dep 行，不进入 `lib/requires.conf`。
  - 不开放插件 session/screensaver hook；session 只保留既有插件 `toggle` 状态重放（受显式开关控制），
    screensaver 不再调用插件实现。
  - `vendor/dynamic-wallpaper` 的 152MB 是数据体积问题，不是插件化理由；是否改为可选图集另行评估。
- [ ] **外围目录依赖收口**：硬规则见 [architecture.md](architecture.md)「依赖方向」。当前越界点（待修）：
  - [x] `menu/menu-about.sh:7`：插件 alias 接管移入 `lib/ui-about.sh` 命令，菜单页只调 `omakase about` 取信息
  - [x] `menu/selector.sh:10`：`image_preview.py` 与依赖移到 `menu/python/`
  - [x] `menu/viewer.sh:22,41`：`ansi_to_ansi.py` / `ansi_to_pango.py` 移到 `menu/python/`
  - [x] `menu/viewer.sh:11,18`：改调 `omakase ui-theme --colors`，不再遍历 `themes/colors`
  - [x] `menu/pages.sh:32,139`：改调 `omakase plugin menu --page/--unplaced/--has-unplaced`，插件归属查询收进插件层
  - [x] `menu/ui.sh:7`：日志重定向改用 `lib/core` 的 path/console 原语
  - [x] `themes/palette.sh:40`：`import config` 改为调用 `omakase config`
  - [x] `themes/palette.sh:132`：改调 `omakase plugin theme`，不再 import plugin/common
  - [x] `themes/palette.sh:155`：主题签名改用 `omakase plugin theme` 的 digest，不再遍历插件文件
  - [x] `themes/palette.sh:174`：渲染引擎移到 `themes/python/render_theme.py`，签名读取同目录引擎
  - [x] `themes/render.sh:9`：执行 `themes/python/render_theme.py`
  - [x] `themes/cli:43`：`import api/notify` 改为调用 `omakase notify`
  - [x] `plugins/*`、`services/*` 当前未发现直接引用 `lib/` 或其他层实现、数据文件
  - [x] `menu/` 收口：预览/ANSI 转换随 `menu/python/` 保留在组件内；主题色路径与插件查询收进 `omakase`；首页可见性改一次轻查询，预算见 `tests/perf/budgets.txt`
  - [x] 收口方式：主题渲染/签名输入、配置读取、通知收进 `omakase` 命令；`themes/` 不再直接依赖其他层
  - [x] 补契约测试扫描 `themes/`：`tests/unit/test_repo_data.py` 现覆盖 `menu/`、`plugins/`、`services/`、`themes/`
- [ ] **依赖审计**：保持 `lib/requires.conf` 只列核心运行时；各系统能力的外部依赖由自身 `doctor` dep 行输出；`setup`/`doctor` 不把插件或可选后端依赖并入核心。待定：`notify-send` 是否从 `bad` 降为 `note`。
- [ ] **可选主题适配组件化**：`themes/render.conf` 中第三方应用输出（alacritty / ghostty / urxvt /
      zathura / btop / fcitx5 等）可逐步改成可选组件自带的 `render.conf` + 模板；核心只留框架 UI 产物
      （rofi / 菜单 / viewer 等）。
- [ ] **`ui-theme` 切换延迟进一步优化（可选，暂不做）**：当前保留 Omakase/themes 边界后，
      full 8.5x / same 4.8x（见 `tests/perf/budgets.txt`）；剩余大头是 themes 子进程启动和插件 manifest 预取。
      备选方案：父进程拉起 themes 子进程后，用 FIFO/临时输入协议与 manifest 预取并行（预计省约 4-5ms，
      代价是通信/清理逻辑）；`python3 -S` 约省 3ms 但影响 site/覆盖率采集；manifest 内部拆并行收益 <1ms。
      签名与渲染、重载已并行，嵌套 `omakase` 回调已消除。
- 暂不做：通用 session/screensaver hook、wallpaper/font/screensaver 插件化、第一方插件停用接口（已删除）。

## setup 优化

- [ ] `bin/omakase-setup`（565 行）把探测 / 软链 / unit / 清单 / 主题 / 卸载全塞在一个文件里，
      又因为「改系统状态」既不进 bash 覆盖率、也没有任何自动化守着。方向：把「只算不做」的部分
      （要建的软链、要载入的 unit、要备份的文件、清单行）变成可断言的计划输出——`--dry-run` 打印
      `动作<TAB>路径`（或加 `--plan`），contract 层就能在沙盒里断言计划而不碰系统；`run()` 本来就
      是 dry-run 与真实执行共用的那一处，改它两边同时受益。
- [ ] `running_wm` / `detect_wallpaper_backend` 是纯读取（`xprop` + 环境变量），可用 stub 单测。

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
- [x] 「关于」页拆分：`fastfetch` 独立为 `plugins/fastfetch`（`alias=about`，缺依赖自动回退到内置系统信息）；
  about 命令只输出终端信息（`lib/ui-about.sh`，插件 alias 可接管）；查看器通过 `omakase menu viewer` 复用 `menu/viewer.sh`；`menu/menu-about.sh` 只把 `omakase about` 交给查看器。后续不满意直接改插件。

## menu 优化

- [ ] `menu-plugins.sh` / `menu-toggles.sh` 都在做「按 index 反查 id」：等第三个列表页出现时抽个
      `page_rows` 辅助（目前两页显示格式不同，还没抽）
- [ ] `plugin toggle --list` 是否应迁移到 `plugin menu` 下：先核对查询类子命令的归属，并重新评估
      `toggle` / `menu` 的子命令与参数命名，避免同一类列表查询分散在两个入口。
- [ ] 复核 `ui-theme --colors`：确认它当前的含义、调用方和是否仍需要作为公开参数；它与其他 `ui-*`
      的参数风格不一致，后续决定是收进统一查询接口、改名还是仅保留内部使用。
- [ ] 插件弹窗菜单与 rofi 解耦：插件中直接弹 rofi 的菜单（如 calendar / launcher / powermenu /
      wifi / bluetooth / audio-output / default-apps 等）后续评估改为经 `omakase menu --gui` 或统一
      界面接口调用，让功能与具体展示后端解耦。
- [ ] `lib/ui-polybar-popup.sh` 与 rofi 解耦：它目前直接启动 rofi 处理弹窗定位，后续与插件弹窗一起
      评估统一的界面调用入口与后端适配方式。
- [ ] menu 页面结构复用：toggles / backends / plugins 的「列表 → 按 index 回查 → 执行动作」结构相似，
      后续评估统一页面模型或公共 helper。
- [ ] 主题页与壁纸页抽象：theme / wallpaper 页面结构很相似，后续评估公共选择页；同时复核 keys 页面
      与它们不一致的结构，确定是否需要统一选择页协议。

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
- [ ] 真 D-Bus / GLib 会话集成不自动化：`lib/sys/screensaver.py` 主循环与 D-Bus 适配层目前只用假模块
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
