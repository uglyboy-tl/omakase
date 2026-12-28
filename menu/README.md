# menu

`menu/` 是 Omakase 的**前端控制面板**：负责设置菜单、只读查看器、选择器交互和页面路由，不承载业务逻辑。

它只依赖自身目录、`lib/core/` 原语和公开的 `omakase` 命令：
- 不 import 其他 `lib/` 模块，不读 `plugins/`、`themes/` 的数据文件或配置。
- 不直接修改配置、业务状态或渲染产物（自身日志与临时文件除外）；所有业务动作都交给 `omakase` 命令完成。
- GUI 菜单固定用 **rofi**（必备依赖），终端 TUI 界面用 fzf；两者分工，rofi 不再做可替换抽象。

## 对外入口

- `omakase menu [页名] [界面选项]`：打开菜单或直达指定页（`--gui` / `--tui`）
- `omakase menu viewer [界面选项] -- <命令...>`：只读查看器，把命令输出展示在 rofi / fzf

## 依赖的 omakase 命令

`menu/` 当前会调用以下命令（全部通过 PATH 中的 `omakase`）：

| 命令 | menu 中的调用形式 | 用途 |
|---|---|---|
| `omakase ui-theme` | `--list`、`--current`、`--preview all`、`--colors-file`、`<主题名>` | 主题页候选/当前值/切换；查看器取当前 `colors.toml` 路径 |
| `omakase ui-wallpaper` | `--list`、`--current`、`--preview all`、`--set-image <路径>`、`<风格名>` | 壁纸页候选/当前值/切换；直接投递单图不记状态 |
| `omakase ui-font` | `ui-font --scope interface\|terminal` 加 `--list`、`--current`、`--preview all`、`<字体名>` | 界面字体页与终端字体页 |
| `omakase ui-keys` | `ui-keys`、`ui-keys --align` | 快捷键页数据；TUI 使用对齐后的显示行 |
| `omakase about` | `about` | 「关于」页内容，经查看器展示 |
| `omakase sys-backend` | `--list [后端]` 列可用后端/当前值或某后端选项（含 `auto（当前：<解析值>）`）、`--set <后端> <值\|auto>` 设置/恢复默认 | 「后端」页与单个后端选择页 |
| `omakase plugin menu` | `--page <页面>`、`--unplaced`、`--toggles` | 计算插件菜单归属、未归属项与开关清单（首页按未归属项是否为空决定显示「插件」页） |
| `omakase plugin run` | `plugin run <id>` | 「设备」「系统」「插件」页执行插件菜单项 |
| `omakase plugin toggle` | `toggle <id> <0\|1>` | 「开关」页翻转开关 |
| `omakase doctor` | `doctor` | 「体检」页运行诊断并交给查看器 |
| `omakase notify` | `notify [-e] <文本>` | 选择器占用、快捷键空、后端设置失败等提示 |

## 界面后端

- `omakase menu` 和 `omakase menu viewer` 是仓库内唯一调到 `menu/` 的入口；其他 `omakase` 业务命令不调用 menu，也不依赖 rofi / fzf。
- **rofi 是 GUI 菜单的必备依赖**：`--gui` 走 rofi，GUI 的参数、主题（`.rasi`）、图标协议直接按 rofi 来，不为其他 GUI launcher 做兼容层。
- **fzf 是终端 TUI 界面的后端**：`--tui` 走 fzf，与 rofi 并行不冲突。
- 页面流程在 `page.sh`（`page_boot` / `page_pick` / `page_loop`），界面后端接口在 `ui.sh`：`--gui` 固定映射 `rofi`、`--tui` 固定映射 `fzf`。
- `ui_show [--prompt] [--font-size] (--file <路径> | -- <命令...>)` 统一负责内容捕获/临时文件清理/展示/返回码；主题 `colors.toml` 路径也由它按后端 `colors` 能力查一次后作为参数注入；具体软件调用、主题/图标协议、ANSI 渲染、加载提示都在 `backends/rofi.sh` 与 `backends/fzf.sh`，业务页面只调 `ui_select` / `ui_show` / `ui_run_with_loading` 和中性能力查询。
- 后端专属的 Python 辅助脚本放在 `menu/backends/<backend>/`（`fzf/` 下有 `image_preview.py`、`image_cache.py`、`ansi_to_ansi.py`，`rofi/` 下有 `ansi_to_pango.py`），共用的 `ansi_parse.py` 放在 `menu/backends/`；`menu/` 顶层不出现具体终端协议的代码。
- 这里的范围只限 menu：rofi 还被 menu 之外的界面组件直接使用（如 `lib/ui-popup.sh`、插件弹窗、主题生成的 rasi 产物），这些地方同样按 rofi 参数直接调用，不做后端抽象。

## 命令输出约定

menu 依赖这些输出契约，而不是后端实现：

- `ui-theme` / `ui-wallpaper` / `ui-font`：列表、当前值和 `--preview` 的 Tab 分隔文本
- `ui-keys`：三列 Tab 分隔文本（`ui-keys --align` 额外保留 TUI 对齐列与原始命令列）
- `sys-backend`：后端/标签/当前值或选项列表的 Tab 分隔文本
- `plugin menu`：`id<TAB>标签`
- `plugin menu --toggles`：`id<TAB>标签<TAB>0\|1`
- `doctor`：人读诊断输出，退出码表示是否有 `bad`

新增页面或功能时，优先复用已有命令；需要新数据时在 `omakase` 命令侧补接口，不在 menu 里直接拼接其他目录的数据。
