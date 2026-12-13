# 待办

- [ ] 弹窗宽度有两处来源：插件传给 `omakase ui-polybar-popup --width` 的值，和 rasi 模板里的 `window { width }`。改一处忘另一处，正常路径和 fallback 的宽度就会不一致。倾向删掉模板里的 `width`。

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

- [ ] `lib/core/cache.sh` 已写好但零调用方：三条路径（rm / 改 / cat）已把 fork 压到最低，暂时保留，待真有 `brightness_cache_seconds` 这类场景再决定接入还是删；接入前不要删。

- [ ] doctor 补一条：polybar 的 `modules-left/center/right` 里引用的模块，是否都有 `[module/名字]` 定义。要递归展开 `include-file`（`~/.config/polybar/*.ini` → `modules/*.ini` + 仓库 `plugins/polybar.ini`），缺定义时 polybar 报 module not found。比现有的 `include-file` 目标存在性检查多一层。
