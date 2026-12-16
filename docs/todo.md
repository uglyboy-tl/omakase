# 待办

- [ ] 弹窗宽度在代码与模板里各写一份（两处来源，改一处忘另一处会让「贴 bar 弹出」和「定位失败回落主题默认位置」宽度不一致）：
  - [ ] `launcher`：`ui-polybar-popup --width 400` + `launcher.rasi.tpl` 的 `width: 400px`
  - [ ] `powermenu`：`--width 371`（主菜单按项数另算）+ `powermenu.rasi.tpl` 的 `width: 371px`
  - [ ] `calendar`：`calendar_view.py` 的 `WIDTH = 440` + `calendar.rasi.tpl` 的 `width: 440px`
  - [ ] 倾向：删掉模板里的 `width`，宽度只由 `ui-polybar-popup` 经 `-theme-str` 带进去

- [ ] 「关于」页整体重新梳理（`menu/menu-about.sh` 把 4 件互不相关的事塞在一起）：
  - [ ] `show_terminal` / `show_gui` 两套预览窗是唯一用到 `show_content` 的页面，`_show_parse_args` / `_show_colors_file` 也跟着住在这个文件里，边界不清
  - [ ] `ABOUT_FALLBACK` 是一整行内联 bash（`printf` + `os-release` + `uptime` + 终端探测），改起来要拆字符串
  - [ ] 依赖 `fastfetch` 时直接跑它，缺失时回落；要不要统一成「总是用 omakase 自己的输出」待定
  - [ ] `_show_colors_file` 直接拼 `$OMAKASE_HOME/themes/colors/<名>/colors.toml`，绕过了 `omakase ui-theme`（全项目唯一一处）
  - [ ] 目标：信息项、预览窗、色板定位各自归位，菜单页只负责「取数据 + 展示」

## 依赖清单（deps.txt）

- [ ] 格式与内容重做（deps.txt 同时是 doctor 的 deps 检查、`omakase-setup` 的 core 校验、README 的安装清单）：
  - [ ] 包名是 Debian/Ubuntu 的，但项目自称发行版无关 —— Arch 上 `libnotify-bin`、`x11-xserver-utils` 并不存在；
        要么补「发行版包名映射」，要么把包名降为参考、检查只以命令 / python 模块为准
  - [ ] 一行只能带一个标记（`[cmd:…]` 与 `[py:…]` 是 `elif`），也表达不了「一组任选其一」：
        `wireplumber` / `pulseaudio-utils` / `alsa-utils` 拆成三行各自报缺，其实有其一即可；
        插件的 `requires` 早就有 `a|b` 语义，deps 这边并不一致
  - [ ] 非 apt 前置条件（i2c 组、systemd 环境里的 DISPLAY/XAUTHORITY、字体、submodule）只有文件尾巴的散文，
        doctor 对其中一部分另写检查，没有结构化条目可查
  - [ ] 没有 lint：重复包名、缺说明、未知分节、标记写坏、分节名拼错全靠人看
  - [ ] 与插件/开关的 `requires` 是两份清单且不交叉校验（`bluetooth` → `bluetoothctl`、`dunst-pause` → `dunstctl`、
        `polybar-float` → `picom polybar xdotool xprop`）；doctor 不检查「插件要的命令有没有在 deps 里登记」
- [ ] 解析器有两份、行为还不一致：doctor 的 `_deps_entries` 取 `[cmd:…]` 的全部候选，`omakase-setup` 的
      `load_core_cmds` 只取第一个（它必须零依赖、不能 import）—— 改格式要同时改两处，且没有断言守着一致
- [ ] 输出：全量 doctor 把 45 个包逐行铺开，缺项不显眼；「默认实现」只有注释里一句
      （bspwm/polybar/rofi/feh/picom/dunst/fzf）；`doctor deps --missing` 只给 tsv，没有安装提示
      （仍不替人装，但可以按发行版给一行命令）
- 倾向：先把解析收成单份可测实现 + lint，再决定格式扩不扩；数据模型上把「包」与「命令/模块」拆开，
      doctor 报「缺哪个命令 → 属于哪个包」

## doctor 优化

- [ ] 退出码别靠 `grep '✗'`：改 `_fail`/`_warn` 计数器（标记或颜色一改就静默失效）
- [ ] 加 `--json`：每个检查返回「状态 + 一句话」，渲染与判定分离（顺带解决退出码）
- [ ] 抽纯函数再单测（不换语言的前提下唯一能提覆盖率的路径）：
  - [ ] polybar `include-file` 的相对路径 + `~`/`$HOME` + 行内 `;` 注释
  - [ ] 配置键枚举、重复键检测（`deps.txt` 解析放到「依赖清单」一节）
- [ ] 补一条检查：polybar 的 `modules-left/center/right` 里引用的模块是否都有 `[module/名字]` 定义。
      要递归展开 `include-file`（`~/.config/polybar/*.ini` → `modules/*.ini` + 仓库 `plugins/polybar.ini`），
      缺定义时 polybar 报 module not found。比现有的 `include-file` 目标存在性检查多一层。
- [ ] 依赖方向：现在 `source themes/palette.sh` 取 `theme_names` 与渲染声明函数（诊断工具读内部）。
      要彻底断开可给 themes/cli 加 `--names` 子命令，或让 doctor 调 `omakase ui-theme --list`（多一次进程）。
- [ ] 覆盖率：`omakase doctor` 全量跑（分节 + 退出码），依赖上面几项
- [ ] 换 python 的判据（不满足就别换）：它吃同层 bash 的私有状态（`plugin_scan_dirs` 的 `_PLUGIN_*`、
      `render_fonts_load`、`KEYS_LABEL`），换语言要么重写扫描（两份会漂）要么全走子进程。
      判据：当「结构化输出」的比例超过「跑命令」时再翻，例如要并发探 50+ 依赖或出 HTML 报告。
- [ ] `lib/doctor.sh`（926 行）按域拆进 `lib/doctor/`：照 `lib/plugin.sh` + `lib/plugin/*.sh` 的形态，
      入口只剩注册、输出原语与主流程，15 个 `doctor_*` 段按域分 3~4 个文件（依赖 / 环境与配置 /
      接线与生成物 之类）。跟「判定与打印分开」一起做：段里现在直接 `_bad` 写 stdout，
      `main` 再 `tee` 后 grep `✗`；拆时换成 `_record <ok|bad|note> <消息>`，退出码、`--json`、
      分段单测三件事一起落地
- [ ] `bin/omakase` 帮助里的 doctor 描述别维护分段清单：现在写 8 段、实际 `doctor()` 有 16 段。
      改成「分段体检，看 `omakase doctor --help`」或由 `doctor_*` 列表生成
- [ ] 壁纸段的适配器相关检查随大改重做：root pixmap 只对 root 系后端、预设依赖命令、`@auto`/`@none`
      解析结果；细节见「壁纸」一节

## 能力层（lib/api）

- [ ] `lib/api/{brightness,clipboard,screenshot}/api.sh` 保留目录形态（`<名字>/api.sh`）不是命名没统一：
      这几块后续还要扩展，先别把 `api.sh` 拍平成 `lib/api/<名字>.sh`；扩展做完再决定收不收拢。
      （`notify.sh` / `volume.sh` 目前是平的；`power/` 有多个子命令所以是目录。）

## 功能缺口（参考 omarchy 的菜单，按「X11 通用 / 我们的分层能不能落」筛过）

- [ ] 开关型（最便宜：写一个插件 toggle 就进开关页、doctor 和菜单，不新增命令面）：
  - [ ] 触控板开关：`xinput` 启停设备（omarchy 的 Hardware > Enable/Disable Touchpad）
  - [x] 屏幕常亮：临时抑制空闲锁屏与 DPMS（omarchy 的 Trigger > Stay Awake）；可挂在本项目自己的
        ScreenSaver D-Bus 的 Inhibit 上，不必再装 caffeine
- [ ] 日常操作缺口：
  - [ ] Wi-Fi / 网络菜单：后端探测 nmcli / iwctl，列网络、连接、断开（omarchy 的 System > Wi-Fi；
        我们连 api 层都没有，是现在最大的功能空缺）
  - [ ] 音频输出设备切换：`wpctl set-default` / `pactl set-default-sink`（omarchy 的 Audio 选择器；
        现在 `volume` 只管音量/静音，不管给哪个设备）
  - [ ] 剪贴板历史：X11 上要个常驻记录（如 clipmenu/clipmenud 或自写），菜单选一条写回 `omakase clipboard`；
        omarchy 的 Trigger > Clipboard History
  - [ ] 夜间色温：gammastep / redshift 二选一，开/关 + 定时（omarchy 的 Hyprsunset；X11 通用）
  - [ ] 显示管理页：xrandr 列输出、开关、镜像、主屏（我们现在只拿 xrandr 给弹窗定位；
        omarchy 的 Hardware 里的笔记本屏/镜像开关）
  - [ ] 输入法 / 键盘布局：fcitx5 启停切换（现在只渲染它的主题）+ setxkbmap 布局切换
  - [ ] 默认应用页：浏览器 / 终端 / 编辑器的 xdg-mime 注册（omarchy 的 Defaults）
  - [ ] Emoji 选择器：列表 + rofi/fzf，选中走 `omakase clipboard`（omarchy 的 Trigger > Emoji）
- [ ] 中等投入：
  - [ ] 录屏：ffmpeg x11grab + 音频，开始/停止 toggle，落 `screenshot_dir`（omarchy 的 Capture > Screenrecord）
  - [ ] Web App 生成：给 URL 生成 `~/.local/share/applications/*.desktop`（Chromium `--app=` 等）
        并能在菜单里增删（omarchy 的 Install > Web App）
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
  - [ ] `deps.txt` 仍只探测不装，但可标「可由 binup 装」，doctor 的缺项一起给这条建议
  - [ ] `omakase-setup --uninstall` 不清理 binup 装的工具（属于用户自己的用户级目录），只提示一句
- [ ] 第一批候选（「功能缺口」里需要外部命令的）：剪贴板历史（clipmenu / greenclip）、夜间色温
      （gammastep / redshift）、录屏（ffmpeg），以包目录里实际有的为准

## menu 优化

- [ ] 页面注册散在四处：`menu/menu` 的 `PAGE_LABEL` + 8 条 `args.add_subcommand`、根页 `menu_items`、
      `menu-system.sh` 的 `SYSTEM_ITEMS` + `case`。收成一张表（页名|标签|归属 root/system|描述）后
      由它生成这四处；加页变成「一行 + 一个 menu-<页>.sh」
- [ ] `menu/ui.sh`（427 行）拆两半：选择器实现（fzf / rofi / 图标 worker / select_ui，约 200 行）与
      页面框架（ui_boot / page_boot / page_pick / menu_loop，约 220 行）
- [ ] `menu-plugins.sh` / `menu-toggles.sh` 都在做「按 index 反查 id」：等第三个列表页出现时抽个
      `page_rows` 辅助（或现在顺手收，两处各约 25 行）

## themes 优化

- [ ] `ui-theme` 切换路径上 `render_signature` 算两次（`render_outputs_current` 一次、`render_theme`
      后台再一次）。有 perf 预算守着，先用着；要省一个 cksum 进程时再合并

## 壁纸

- [ ] `doctor` 的壁纸检查按适配器分流：预设带命令依赖（gsettings/qdbus/xfconf-query/pcmanfm）、
      报 `@auto`/`@none` 解析结果；倾向加 `ui-wallpaper --check` 由 doctor 调（当前已做：@auto/@none
      识别、非 root 系适配器跳过根窗口检查）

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

## 测试体系

- [ ] 覆盖率第二批（剩下的缺口都需要真桌面或 pty）：
  - [ ] `menu/ui.sh` 的图标预览分支（rofi `-theme` + `_rofi_icon_worker`）
  - [ ] 多轮菜单：连选两项后 `-selected-row` 回到上次位置
  - [ ] `tools/capture.sh` 完整流程（tmux 布局 → 切分辨率 → ghostty → 截图 → 还原）
  - [ ] `lib/sys-sxhkd.sh`（守护进程）、`lib/sys-screensaver/service.py`（D-Bus 服务）
  - [ ] `plugins/bluetooth` 的菜单交互（扫描 / 配对 / 连接）
  - [ ] `lib/python/image_cache.py` 的缓存失效路径（不依赖桌面，可纯函数测）
- [ ] 补齐产品覆盖率（`uv run pytest --product-cov -n0`）：python 与 bash 都不到一半；
      `lib/sys-screensaver/service.py` 与 `lib/python/image_preview.py` 几乎为 0，优先补
- [ ] 属性测试第二批（收益递减，有真实 bug 再补）：`ansi_to_ansi` 往返、`image_cache` 幂等、
      `lib/config.sh` 读任意坏配置不崩
- [ ] `tests/conftest.py` 里的 `--product-cov` 接线（约 100 行：pytest_addoption / configure /
      unconfigure + sitecustomize + BASH_ENV）挪到 `tests/support/product_cov.py`，conftest 只留 fixture
- [ ] 仓库数据契约收口到 `tests/unit/test_repo_data.py`：插件 conf 合法、主题键与模板引用一致、
      render.conf 每行可解析、`deps.txt` lint（见「依赖清单」）；可选：pre-commit 加 local hook 只跑它
- [ ] 覆盖率补的优先级：先 `lib/sys-screensaver/service.py`（`Saver` 状态机喂假 `idle_seconds()` 就能测，
      不需要真 D-Bus / X）→ 再补 `tools/capture.sh`、`sys-sxhkd` 这类 pty / 真环境
- [ ] `AGENTS.md` 的用例条数（写 449，实际 476）会漂：删掉数字只留命令
- [ ] 常驻进程的空闲开销没有护栏：perf 现在守启动 / 菜单 / 渲染，`sys-session --watch` 每 5s 一次
      `_x_inode`（xprop）、屏保服务每 TICK 醒一次都没人看着；给「空闲 N 分钟内的 fork / 唤醒次数」立预算
      （omarchy 用 LD_PRELOAD shim 守空闲 30s 零 fork；我们 `support/trace.py` 数 bash 进程就够）
