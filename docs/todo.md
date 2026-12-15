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

- [ ] `lib/core/cache.sh` 已写好但零调用方：三条路径（rm / 改 / cat）已把 fork 压到最低，暂时保留；接入前不要删。

## 主题渲染性能（`themes/render.sh`）

换主题约 116ms、同主题短路约 53ms（`ui-theme nord`，沙盒、rofi 秒退）；继续压的空间：

- [ ] 18 个 `sed` 并行（19ms）→ 单个 `awk` 进程（实测 4.5ms）。前提是配一条「awk 与 sed
      输出逐字节一致」的金标准测试（18 个模板里 17 个已一致，`rxvt-colors` 只差结尾换行）。
- [ ] `plugin paths --all render.conf`（19ms）与 `config`（10ms）用 `lib/core/cache.sh` 做
      30–60s TTL，插件 enable/disable 时清；短路路径也吃这两块。
- [ ] `render_sed_script`（7–9ms）磁盘缓存：键 = colors.toml 元数据 + 字体/尺寸/图标/圆角。
- [ ] 签名（6ms）已在渲染路径放后台；短路路径没有可重叠的活，只能换成元数据签名
      （6→3ms），但那把语义退化成「信 mtime」，暂不做。

## 其它入口的性能（审计出、待判断）

已进 `tests/perf/budgets.txt` 监控，是否优化/删除待定。发现的问题：

- 菜单组已收口：`menu` 21ms（共享底座）+ 三路并行取数 ~25ms 是下限，theme / wallpaper /
  terminal-font 都在 46–52ms。菜单里只剩 `menu keys` 的 Python 启动与 `ui-theme` 的全量渲染。
- [ ] `ui-keys`（32ms）与 `menu keys`（68ms）不是同级实现：后者 = 起一个 `omakase ui-keys` 子进程
      （32ms）+ `python3 column_align`（12ms）+ 选择器（~8ms，真机 ~30ms）+ 菜单壳（8ms）。
      `ui-keys` 本身 32ms 里 18.7ms 是 `sxhkd_shortcuts.py`（解释器启动 11ms + 解析 8ms）。
  - [ ] 单进程对齐不可行：mawk 是字节序（`length` 数字节），本机无 `column`/`gawk`，bash 只数字符不数宽度，
        CJK 列会错位；`python3 -S` 能省 3.5ms 但会让 column_align 逃出子进程覆盖率记录，不做。
        可行途径只剩缓存对齐结果（按行哈希，warm ≈2ms），且得由 `ui-keys` 自己提供（menu 不能读
        cache 目录），大约 10ms。
  - [ ] 真正的大头是搬走 `sxhkd_shortcuts.py` 的解释器成本（两者都付）：需重写 `{a,b}` 展开，
        有属性测试兜底，但风险与收益要单独评估。
- [x] `menu terminal-font` 的样张改批量：`ui-terminal-font --preview all` 一次给出「字体<TAB>路径」
      （索引文件记路径，不靠目录反查——反查要先算哈希，每家一次 fork），缺的当场并行补一次。
      `menu terminal-font` warm 133 → 59ms。没有 mtime 校验：样张只在首次生成，重装字体后要删
      `cache/font-preview` 或递增 `cache_ver` 才会更新——命中一次 `stat` 就会吃掉批量收益。
- [x] `menu wallpaper` 慢在 `wallpaper_previews` 用 `$( )` 包 `wallpaper_preview`：每个风格一个子 shell
      （25 套 = 25 次 fork）。两个函数本来就把结果放在 `_WALLPAPER_*`，直接读即可：
      `--preview all` 93 → 28ms，`menu wallpaper` 120 → 62ms。
- [ ] `plugin run bluetooth`（71ms / 1100 命令 / 0 次嵌套 boots）：既不后端也不启动，是逐行 bash
      解析 `bluetoothctl` 输出的循环。改成一次 `awk` 提字段；它在点击路径上，用户能感到。
- [ ] `volume up` / `brightness up` 的后端降级链在「后端存在但输出为空」时会把 4 个后端都试一遍；
      真实环境少见，暂不动。
- [x] 菜单底座 `menu/ui.sh`：`ui_boot` 里最肥的是 `log.redirect`（每页都走）。它有一次
      `$(basename …)` + `$(log.path …)` + `$(path.log_dir)` 三个 fork，改成纯 bash 展开与
      同进程取变量（`path.log_dir > /dev/null` 让 `:=` 赋值落到当前 shell）。每页 −2.5ms。
      剩下的 `core/console.sh` 的 `mkdir -p` 也加了 `[ -d ]` 短路（每页再 −1ms 的 fork，代价 +1 条 bash 命令）。
      唯一没动的是 `log.trim` 的 `stat`：要省得降低它调用频率，不值。
- [ ] 归因方法（之后行情变了重判）：绝对 ms 只能排序，要分「我们的循环重」与「外部后端慢」，得看
      「进程数 / 命令数 / 外部 fork 数」：fork 少而命令多 = bash 循环重；fork 多 = 外部调用。

## doctor 优化

- [ ] 退出码别靠 `grep '✗'`：改 `_fail`/`_warn` 计数器（标记或颜色一改就静默失效）
- [ ] 加 `--json`：每个检查返回「状态 + 一句话」，渲染与判定分离（顺带解决退出码）
- [ ] 抽纯函数再单测（不换语言的前提下唯一能提覆盖率的路径）：
  - [ ] polybar `include-file` 的相对路径 + `~`/`$HOME` + 行内 `;` 注释
  - [ ] `deps.txt` 分节解析、配置键枚举、重复键检测
- [ ] 补一条检查：polybar 的 `modules-left/center/right` 里引用的模块是否都有 `[module/名字]` 定义。
      要递归展开 `include-file`（`~/.config/polybar/*.ini` → `modules/*.ini` + 仓库 `plugins/polybar.ini`），
      缺定义时 polybar 报 module not found。比现有的 `include-file` 目标存在性检查多一层。
- [ ] 依赖方向：现在 `source themes/palette.sh` 取 `theme_names` 与渲染声明函数（诊断工具读内部）。
      要彻底断开可给 themes/cli 加 `--names` 子命令，或让 doctor 调 `omakase ui-theme --list`（多一次进程）。
- [ ] 覆盖率：`omakase doctor` 全量跑（分节 + 退出码），依赖上面几项
- [ ] 换 python 的判据（不满足就别换）：它吃同层 bash 的私有状态（`plugin_scan_dirs` 的 `_PLUGIN_*`、
      `render_config_load`、`KEYS_LABEL`），换语言要么重写扫描（两份会漂）要么全走子进程。
      判据：当「结构化输出」的比例超过「跑命令」时再翻，例如要并发探 50+ 依赖或出 HTML 报告。

## setup 优化

- [ ] `bin/omakase-setup`（565 行）把探测 / 软链 / unit / 清单 / 主题 / 卸载全塞在一个文件里，
      又因为「改系统状态」既不进 bash 覆盖率、也没有任何自动化守着。方向：把「只算不做」的部分
      （要建的软链、要载入的 unit、要备份的文件、清单行）变成可断言的计划输出——`--dry-run` 打印
      `动作<TAB>路径`（或加 `--plan`），contract 层就能在沙盒里断言计划而不碰系统；`run()` 本来就
      是 dry-run 与真实执行共用的那一处，改它两边同时受益。
- [ ] `running_wm` / `detect_wallpaper_backend` 是纯读取（`xprop` + 环境变量），可用 stub 单测。

## 测试体系

- [ ] 覆盖率第二批（剩下的缺口都需要真桌面或 pty）：
  - [ ] `menu/ui.sh` 的图标预览分支（rofi `-theme` + `_rofi_icon_worker`）
  - [ ] 多轮菜单：连选两项后 `-selected-row` 回到上次位置
  - [ ] `themes/capture.sh` 完整流程（tmux 布局 → 切分辨率 → ghostty → 截图 → 还原）
  - [ ] `lib/sys-sxhkd.sh`（守护进程）、`lib/sys-screensaver/service.py`（D-Bus 服务）
  - [ ] `plugins/bluetooth` 的菜单交互（扫描 / 配对 / 连接）
  - [ ] `lib/python/image_cache.py` 的缓存失效路径（不依赖桌面，可纯函数测）
- [x] `pytest-randomly` 打乱顺序：已接入，seed 随失败输出，可用 `--randomly-seed=<n>` 复现
- [x] `hypothesis` 属性测试：覆盖 5 个模块后收口（清单与性质见 `tests/unit/test_properties.py`）
- [ ] 补齐产品覆盖率（`uv run pytest --product-cov -n0`）：python 与 bash 都不到一半；
      `lib/sys-screensaver/service.py` 与 `lib/python/image_preview.py` 几乎为 0，优先补
- [ ] 属性测试第二批（收益递减，有真实 bug 再补）：`ansi_to_ansi` 往返、`image_cache` 幂等、
      `lib/config.sh` 读任意坏配置不崩
- [x] **不引入 `hyperfine`**：`pytest-benchmark` 已覆盖热身/多轮/min/基线对比，临时 A/B 才装
