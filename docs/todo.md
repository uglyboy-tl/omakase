# 待办

- [ ] 「关于」页整体重新梳理（`menu/menu-about.sh` 把几件互不相关的事塞在一起）：
  - [ ] 依赖 `fastfetch` 时直接跑它，缺失时回落；要不要统一成「总是用 omakase 自己的输出」待定
  - [ ] 目标：信息项、预览窗、色板定位各自归位，菜单页只负责「取数据 + 展示」（预览窗已拆到 `menu/viewer.sh`，
    `ABOUT_FALLBACK` 已拆成 `about_output()`）

## 功能缺口（参考 omarchy 的菜单，按「X11 通用 / 我们的分层能不能落」筛过）

- [ ] 日常操作缺口：
  - [ ] 剪贴板历史：X11 上要个常驻记录（如 clipmenu/clipmenud 或自写），菜单选一条写回剪贴板（用 xclip）；
        omarchy 的 Trigger > Clipboard History
  - [ ] 显示管理页：xrandr 列输出、开关、镜像、主屏（我们现在只拿 xrandr 给弹窗定位；
        omarchy 的 Hardware 里的笔记本屏/镜像开关）
  - [ ] 输入法 / 键盘布局：fcitx5 启停切换（现在只渲染它的主题）+ setxkbmap 布局切换
  - [ ] 蓝牙 / 无线网络插件补开关：后续各自加 toggle（启用 / 停用适配器或射频），自动进入「开关」页
  - [ ] Emoji 选择器：列表 + rofi/fzf，选中写剪贴板（用 xclip，omarchy 的 Trigger > Emoji）
- 明确不搬：系统包的安装/卸载、包渠道与内核、Secure Boot/TPM/快照回滚/重置（系统层，不碰；
  用户级二进制小工具另见「小工具安装」）；
  Hyprland 专属的工作区布局/动画/gaps/圆角/透明度/dock/bar 位置（bar 是默认实现，配置归用户）；
  AI/agent/本地模型/听写；硬件机型补丁与 dGPU 切换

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

## menu 优化

- [ ] 第一方插件菜单归属已集中到 `menu/pages.sh` 的 `MENU_PLUGIN_PLACEMENTS`；后续若要插件自己声明
      放置位置，再从这里迁移（当前保持集中声明，避免插件.conf 与页面表两处漂移）
- [ ] `menu-plugins.sh` / `menu-toggles.sh` 都在做「按 index 反查 id」：等第三个列表页出现时抽个
      `page_rows` 辅助（目前两页显示格式不同，还没抽）
- [ ] 系统页新增配置项待接入（在 `menu/pages.sh` 的 `MENU_CONFIG_ITEMS` 声明键、标签与候选命令，
      候选值由对应 API 的 `--choices` 选项提供；带样张/重渲染的独立能力做成 `omakase ui-*`，需要时再抽共享协议）：
  - [ ] `locker_command`：预设（i3lock/slock/xsecurelock/betterlockscreen）+ 自定义命令
  - [ ] `wallpaper_command`：`@auto` / 内置预设 / `@none` / 自定义命令
  - [ ] 其余数值/屏保项是否值得进系统页待定（`screensaver_*`、`volume_step`、`brightness_step`、`bluetooth_scan_seconds`）

## setup 优化

- [ ] `bin/omakase-setup`（565 行）把探测 / 软链 / unit / 清单 / 主题 / 卸载全塞在一个文件里，
      又因为「改系统状态」既不进 bash 覆盖率、也没有任何自动化守着。方向：把「只算不做」的部分
      （要建的软链、要载入的 unit、要备份的文件、清单行）变成可断言的计划输出——`--dry-run` 打印
      `动作<TAB>路径`（或加 `--plan`），contract 层就能在沙盒里断言计划而不碰系统；`run()` 本来就
      是 dry-run 与真实执行共用的那一处，改它两边同时受益。
- [ ] `running_wm` / `detect_wallpaper_backend` 是纯读取（`xprop` + 环境变量），可用 stub 单测。

## 升级与迁移

- [ ] 升级步骤散在文档里：`git pull && git submodule update --init && ./bin/omakase-setup`，
      漏一步就是 unit / 软链 / 生成物还是旧的；考虑由 setup（或独立 `omakase update`）一次做完，
      并顺带重渲染主题、重放开关（现在开关要到重新登录才重放）
- [ ] 状态布局变了没有迁移机制：上一回 `$XDG_STATE_HOME/omakase/toggles/` → `plugins/<id>.toggle`
      只是当时决定不管。照 omarchy 的形态做轻量版：`migrations/<时间戳>.sh` + 每用户完成标记
      （`$XDG_STATE_HOME/omakase/migrations/<名>`），setup 升级时按序执行没做过的；脚本幂等，
      失败不写标记（下次重试）。平时目录为空，只有真改布局才加文件

## 内置插件停用

- [ ] 允许用用户配置停用第一方插件（当前 `manage.sh` 拒绝第一方启用/停用，状态固定 `bundled`）：
      - 状态：`plugins.conf` 需新增 `disabled=`（现有 `enabled=` 只表达第三方白名单），
        `plugin_state` / `plugin_require_enabled` / `plugin_active_dirs` / menu / toggle 统一查
      - 静态装配要先解决：`plugins/polybar.ini` 手写 include 的第一方模块、`setup` 预先链的
        `omakase-plugin-*.sxhkd` 不会随 disable 退场（菜单隐藏了但 bar/键位还在）
      - 开关：`plugin toggle --apply-all` 直接遍历 state 文件，disable 后登录仍会启动后端；
        还需决定 disable 时旧状态是清掉还是保留
      - 渲染：disable 后 `render.conf` 产物要停更（已有旧产物是否清理另定）
      - 建议先只开放无静态装配的纯 `menu_label`/`toggle` 内置插件；带 bar/键位/渲染的等生成式装配

## 测试体系

- [x] 补齐产品覆盖率（`uv run pytest --product-cov -n0`）：python 主线已高覆盖（`image_preview.py` /
      `service.py` 长尾错误处理已补，剩 D-Bus/GLib 主循环与 `__main__`）；`service.py` 的 D-Bus/GLib
      主循环用假模块测了接线，真 D-Bus 会话集成不在自动化内
- [x] 属性测试第二批：`ansi_to_ansi` 往返、`image_cache` 幂等、`lib/config.sh` 读任意坏配置不崩
      （注意 local.conf 是 source 的 shell，范围只含坏值/坏格式）
- [x] 常驻进程空闲开销护栏：`sys-session --watch` 用 `support/trace.py` 的 `trace_soak` 跳过启动阶段量
      空闲窗口（预算在 `tests/perf/budgets.txt` 的 idle 行）；屏幕服务空闲 tick 由单测锁零 fork
- [ ] bash 行覆盖率仍偏低（约 58.4%）：低于 40% 的插件（`audio-output` / `default-apps` / `wifi` 等）
      尚未补齐，`plugins/` 46.8%、`menu/` 62.7%；决定是补用例还是接受插件装配分支不测
- [ ] 真 D-Bus / GLib 会话集成不自动化：`lib/sys-screensaver/service.py` 主循环与 D-Bus 适配层目前只用假模块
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
