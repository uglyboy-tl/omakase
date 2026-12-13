# 待办

- [ ] 弹窗宽度有两处来源：插件传给 `omakase ui-polybar-popup --width` 的值，和 rasi 模板里的 `window { width }`。改一处忘另一处，正常路径和 fallback 的宽度就会不一致。倾向删掉模板里的 `width`。

- [ ] menu 链路整体优化：打开一次菜单会串行起多个 omakase 进程
  - [ ] `menu/menu:71` 调 `omakase plugin menu`（只为判断有无插件页）
  - [ ] `menu-theme.sh` / `menu-wallpaper.sh` / `menu-font.sh` 各调 3 次（`--current`、`--list`、`--preview`），选完再执行一次
  - [ ] `menu-plugins-toggles.sh:19,25` 调两次 `omakase plugin toggle --list`，选完再执行
  - [ ] `menu-plugins.sh:18` 调 `omakase plugin menu`
  - [ ] `menu-keys.sh:19` 调 `omakase ui-keys`，`menu-about.sh:16` 调 `omakase ui-theme --current`
  - [ ] 目标：同一页的多次调用合并成一次；能直接读状态文件的不起子进程

- [ ] `lib/core/cache.sh` 已写好但零调用方：三条路径（rm / 改 / cat）已把 fork 压到最低，暂时保留，待真有 `brightness_cache_seconds` 这类场景再决定接入还是删；接入前不要删。

- [ ] doctor 补一条：polybar 的 `modules-left/center/right` 里引用的模块，是否都有 `[module/名字]` 定义。要递归展开 `include-file`（`~/.config/polybar/*.ini` → `modules/*.ini` + 仓库 `plugins/polybar.ini`），缺定义时 polybar 报 module not found。比现有的 `include-file` 目标存在性检查多一层。
