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
      `render_fonts_load`、`KEYS_LABEL`），换语言要么重写扫描（两份会漂）要么全走子进程。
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
- [ ] 补齐产品覆盖率（`uv run pytest --product-cov -n0`）：python 与 bash 都不到一半；
      `lib/sys-screensaver/service.py` 与 `lib/python/image_preview.py` 几乎为 0，优先补
- [ ] 属性测试第二批（收益递减，有真实 bug 再补）：`ansi_to_ansi` 往返、`image_cache` 幂等、
      `lib/config.sh` 读任意坏配置不崩
