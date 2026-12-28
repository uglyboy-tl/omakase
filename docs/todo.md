# 待办

架构收口已完成的部分不再保留，只剩下面三个专题；其他功能与测试待办照旧。

## 架构收口遗留

### doctor 重构

- [ ] **能力诊断聚合**：`lib/doctor/probes.sh` 的五个分节（capabilities / plugins / render / wiring / artifacts）
      还只是占位 note；非后端能力的 `*_doctor`（如 `sys_imagemagick_doctor`、`sys_font_doctor`）尚未被
      `omakase doctor` 聚合（后端域已通过 `sys_backend_call ... doctor` 接入）。按各能力输出
      `check` / `dep` 行、`doctor` 只聚合的原则补齐。
- [ ] **依赖审计**：与 setup 重构一起梳理核心依赖检查——哪些仍需运行时自动检查、哪些只作为系统级前提。

### setup 重构

- [ ] `bin/omakase-setup`（565 行）把探测 / 软链 / unit / 清单 / 主题 / 卸载全塞在一个文件里，
      又因为「改系统状态」既不进 bash 覆盖率、也没有任何自动化守着。方向：把「只算不做」的部分
      （要建的软链、要载入的 unit、要备份的文件、清单行）变成可断言的计划输出——`--dry-run` 打印
      `动作<TAB>路径`（或 `--plan`），contract 层就能在沙盒里断言计划而不碰系统；`run()` 本来就
      是 dry-run 与真实执行共用的那一处，改它两边同时受益。
- [ ] `running_wm` / `detect_wallpaper_backend` 是纯读取（`xprop` + 环境变量），可用 stub 单测。

### ui-popup 定位探测（有特殊性）

- [ ] **依赖降级**：`xdotool` 非 X11 默认安装，`xrandr` 属 `x11-xserver-utils`，`bspc` 仅 bspwm；
      目前缺 `xrandr` 时退回 `xdotool getdisplaygeometry`，两者都缺则放弃定位（退到主题默认位置）。
      后续评估用 Python `ctypes` 直调 `libX11`（`XQueryPointer` / `XGetGeometry`；多屏补 `libXrandr`）
      替代 `xdotool`，`xrandr` 缺失时用 `xdpyinfo` 或 `libX11` 尺寸兜底。
- 说明：GUI 弹窗已固定按 rofi 参数直接调用（rofi 是必备依赖），这条只处理定位探测的工具依赖。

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
