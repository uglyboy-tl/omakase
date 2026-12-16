# 待办

- [ ] 弹窗宽度在代码与模板里各写一份（两处来源，改一处忘另一处会让「贴 bar 弹出」和「定位失败回落主题默认位置」宽度不一致）：
  - [ ] `launcher`：`ui-polybar-popup --width 400` + `launcher.rasi.tpl` 的 `width: 400px`
  - [ ] `powermenu`：`--width 371`（主菜单按项数另算）+ `powermenu.rasi.tpl` 的 `width: 371px`
  - [ ] `calendar`：`calendar_view.py` 的 `WIDTH = 440` + `calendar.rasi.tpl` 的 `width: 440px`
  - [ ] 倾向：删掉模板里的 `width`，宽度只由 `ui-polybar-popup` 经 `-theme-str` 带进去

- [ ] 「关于」页整体重新梳理（`menu/menu-about.sh` 把几件互不相关的事塞在一起）：
  - [ ] 依赖 `fastfetch` 时直接跑它，缺失时回落；要不要统一成「总是用 omakase 自己的输出」待定
  - [ ] 目标：信息项、预览窗、色板定位各自归位，菜单页只负责「取数据 + 展示」（预览窗已拆到 `menu/viewer.sh`，
    `ABOUT_FALLBACK` 已拆成 `about_output()`）

## doctor 优化

- [ ] 依赖方向：现在 `source themes/palette.sh` 取 `theme_names` 与渲染声明函数（诊断工具读内部）。
      要彻底断开可给 themes/cli 加 `--names` 子命令，或让 doctor 调 `omakase ui-theme --list`（多一次进程）。
- [ ] 换 python 的判据（不满足就别换）：它吃同层 bash 的私有状态（`plugin_scan_dirs` 的 `_PLUGIN_*`、
      `render_fonts_load`、`KEYS_LABEL`），换语言要么重写扫描（两份会漂）要么全走子进程。
      判据：当「结构化输出」的比例超过「跑命令」时再翻，例如要并发探 50+ 依赖或出 HTML 报告。

## 能力层（lib/api）

- [ ] `lib/api/{brightness,clipboard,screenshot}/api.sh` 保留目录形态（`<名字>/api.sh`）不是命名没统一：
      这几块后续还要扩展，先别把 `api.sh` 拍平成 `lib/api/<名字>.sh`；扩展做完再决定收不收拢。
      （`notify.sh` / `volume.sh` 目前是平的；`power/` 有多个子命令所以是目录。）

## 功能缺口（参考 omarchy 的菜单，按「X11 通用 / 我们的分层能不能落」筛过）

- [ ] 开关型（最便宜：写一个插件 toggle 就进开关页、doctor 和菜单，不新增命令面）：
  - [ ] 触控板开关：`xinput` 启停设备（omarchy 的 Hardware > Enable/Disable Touchpad）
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
  - [ ] 依赖声明仍只探测不装，但可标「可由 binup 装」，doctor 的缺项一起给这条建议
  - [ ] `omakase-setup --uninstall` 不清理 binup 装的工具（属于用户自己的用户级目录），只提示一句
- [ ] 第一批候选（「功能缺口」里需要外部命令的）：剪贴板历史（clipmenu / greenclip）、夜间色温
      （gammastep / redshift）、录屏（ffmpeg），以包目录里实际有的为准

## menu 优化

- [ ] `menu-plugins.sh` / `menu-toggles.sh` 都在做「按 index 反查 id」：等第三个列表页出现时抽个
      `page_rows` 辅助（目前两页显示格式不同，还没抽）

## setup 优化

- [ ] 依赖检查模型重做：不再把 `deps.txt` 当中心清单逐包检查（特别是可选依赖，如音量后端
      `wireplumber`/`pactl`/`alsa-utils` 三选一、插件 `requires`），而是从各具体文件里就地声明的
      依赖来检查（插件 `plugin.conf` 的 requires、壁纸预设/渲染目标/服务脚本等各自需要的命令或模块），
      doctor 与 setup 收拢这些声明；`deps.txt` 只留作安装参考或删除，并删掉 `bin/omakase-setup` 里
      `load_core_cmds` 这份并存的 deps 解析器。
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
  - [ ] `menu/selector.sh` 的图标预览分支（rofi `-theme` + `_rofi_icon_worker`）
  - [ ] 多轮菜单：连选两项后 `-selected-row` 回到上次位置
  - [ ] `tools/capture.sh` 完整流程（tmux 布局 → 切分辨率 → ghostty → 截图 → 还原）
  - [ ] `lib/sys-sxhkd.sh`（守护进程）、`lib/sys-screensaver/service.py`（D-Bus 服务）
  - [ ] `plugins/bluetooth` 的菜单交互（扫描 / 配对 / 连接）
  - [ ] `lib/python/image_cache.py` 的缓存失效路径（不依赖桌面，可纯函数测）
- [ ] 补齐产品覆盖率（`uv run pytest --product-cov -n0`）：python 与 bash 都不到一半；
      `lib/python/image_preview.py` 仍几乎为 0；`lib/sys-screensaver/service.py` 的状态机已有单测，
      D-Bus/GLib 主循环未测
- [ ] 属性测试第二批（收益递减，有真实 bug 再补）：`ansi_to_ansi` 往返、`image_cache` 幂等、
      `lib/config.sh` 读任意坏配置不崩
- [ ] `tests/conftest.py` 里的 `--product-cov` 接线（约 100 行：pytest_addoption / configure /
      unconfigure + sitecustomize + BASH_ENV）挪到 `tests/support/product_cov.py`，conftest 只留 fixture
- [ ] 仓库数据契约收口到 `tests/unit/test_repo_data.py`：插件 conf 合法、主题键与模板引用一致、
      render.conf 每行可解析；可选：pre-commit 加 local hook 只跑它
- [ ] 覆盖率补的优先级：先 `lib/python/image_preview.py` → 再补 `tools/capture.sh`、`sys-sxhkd`、
      `sys-screensaver` 的 D-Bus 主循环这类 pty / 真环境
- [ ] `AGENTS.md` 的用例条数（写 449，实际 476）会漂：删掉数字只留命令
- [ ] 常驻进程的空闲开销没有护栏：perf 现在守启动 / 菜单 / 渲染，`sys-session --watch` 每 5s 一次
      `_x_inode`（xprop）、屏保服务每 TICK 醒一次都没人看着；给「空闲 N 分钟内的 fork / 唤醒次数」立预算
      （omarchy 用 LD_PRELOAD shim 守空闲 30s 零 fork；我们 `support/trace.py` 数 bash 进程就够）
