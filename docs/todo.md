# 待办

- [ ] 弹窗宽度在代码与模板里各写一份（两处来源，改一处忘另一处会让「贴 bar 弹出」和「定位失败回落主题默认位置」宽度不一致）：
  - [ ] `launcher`：`ui-polybar-popup --width 400` + `launcher.rasi.tpl` 的 `width: 400px`
  - [ ] `powermenu`：`--width 371`（主菜单按项数另算）+ `powermenu.rasi.tpl` 的 `width: 371px`
  - [ ] `calendar`：`calendar_view.py` 的 `WIDTH = 440` + `calendar.rasi.tpl` 的 `width: 440px`
  - [ ] 倾向：删掉模板里的 `width`，宽度只由 `ui-polybar-popup` 经 `-theme-str` 带进去

- [ ] menu 链路优化（**优先级低**：端到端 64-79ms，在 100ms 感知阈值内，用户目前感觉不到）
  - 基线（30 次平均）：页面自身 13.7ms（bash 1.2 + `source menu/ui.sh` 3.0 + args 2.1 + `ui_boot` 7.5）、每次 `omakase` 子进程 ≈ 18.6ms、rofi 启动 29ms
  - 端到端：第一页 64 / 主题 71 / 壁纸 68 / 字体 72 / 快捷键 79 / 关于 26 + fastfetch 18
  - [ ] 会推过 100ms 的三处：`ui-keys` 的 36ms、while 循环连选（每轮再 +26ms）、冷启动（`fc-list` / `find` 真读盘）
  - [ ] **实现缺陷，顺手可改**：`theme_names` 的 `find | xargs -n1 basename`（20 个主题 = 20 次 fork，19.8 → 5.5ms）
  - [ ] **实现缺陷，顺手可改**：`menu-plugins-toggles.sh:19,25` 调两次 `omakase plugin toggle --list`，key 就在 items 里（省 19.5ms）
  - [ ] **逻辑重复**：`menu-theme.sh` / `menu-wallpaper.sh` / `menu-font.sh` 每轮重取 `--current`（只在切换后变，省 12ms/轮）
  - [ ] **需改接口，暂不做**：合并 `--current` + `--list` 为一次调用（省 12-14ms，但动 `ui-theme`/`ui-wallpaper`/`ui-font` 的 args）
  - [ ] **需改接口，暂不做**：`--current` / `--list` 并行（省 12ms，输出捕获变复杂）
  - [ ] `menu/menu:71` 与 `menu-plugins.sh:18` 的 `omakase plugin menu`（16ms）：只快路径化不了，除非第一页永远显示「插件」项（改行为）
  - [ ] `ui_boot` 的 7.5ms：`SELECTOR_UI` 已定成 gui/tui 时不该再走 `selector_available_ui` 探测

- [ ] `doctor` 现在 `source themes/palette.sh` 取 `theme_names` 与渲染声明函数，是新增的依赖方向（诊断工具读内部，可接受）。要彻底断开可给 themes/cli 加 `--names` 子命令，或让 doctor 调 `omakase ui-theme --list`（多一次进程）。

- [ ] 「关于」页整体重新梳理（`menu/menu-about.sh` 95 行，塞了 4 件互不相关的事）：
  - [ ] `show_terminal` / `show_gui` 两套预览窗是唯一用到 `show_content` 的页面，`_show_parse_args` / `_show_colors_file` 也跟着住在这个文件里，边界不清
  - [ ] `ABOUT_FALLBACK` 是一整行内联 bash（`printf` + `os-release` + `uptime` + 终端探测），改起来要拆字符串
  - [ ] 依赖 `fastfetch` 时直接跑它，缺失时回落；要不要统一成「总是用 omakase 自己的输出」待定
  - [ ] `_show_colors_file` 直接拼 `$OMAKASE_HOME/themes/colors/<名>/colors.toml`，绕过了 `omakase ui-theme`（全项目唯一一处）
  - [ ] 目标：信息项、预览窗、色板定位各自归位，菜单页只负责「取数据 + 展示」

- [ ] `lib/core/cache.sh` 已写好但零调用方：三条路径（rm / 改 / cat）已把 fork 压到最低，暂时保留，待真有 `brightness_cache_seconds` 这类场景再决定接入还是删；接入前不要删。

- [ ] doctor 补一条：polybar 的 `modules-left/center/right` 里引用的模块，是否都有 `[module/名字]` 定义。要递归展开 `include-file`（`~/.config/polybar/*.ini` → `modules/*.ini` + 仓库 `plugins/polybar.ini`），缺定义时 polybar 报 module not found。比现有的 `include-file` 目标存在性检查多一层。
