# 使用

## 安装

```bash
git clone <repo> ~/.local/share/omakase && cd "$_"
git submodule update --init   # 可选：动态壁纸图源（后端与其它功能不需要）
./bin/omakase-setup           # 幂等；--dry-run 只看会做什么
omakase doctor
```

安装器只链 `bin/`、装 unit 并启动、首次渲染主题；不装依赖，不覆盖文件（覆盖前备份）。
依赖声明：系统能力的依赖信息直接写在对应 `lib/sys/` 代码里，插件级依赖写 `plugin.conf`，开关写 `toggle requires`，渲染目标写 `render.conf`；`omakase doctor` 体检缺口，`omakase doctor <能力>` / `omakase doctor plugin <id>` 探查具体原因。

## 命令

```
omakase menu           设置菜单
omakase ui-theme       换主题      --list / --current / --preview <名|all> / --colors-file [主题]（all 为保留值）
omakase ui-wallpaper         动态壁纸  --list / --current / --preview <名|all> / --refresh / --set-image <路径>；给风格名切换；后端选择见 `omakase sys-backend --list wallpaper`
omakase ui-font       换字体（--scope interface|terminal，默认 interface）
omakase ui-keys        快捷键一览
omakase config set     写配置到 local.conf（<键> <值>；值等于默认值时删掉该行，只允许 defaults 已声明的键）
omakase config reset   删除 local.conf 里的配置行，恢复默认值
omakase sys-backend    后端配置：--list [后端] 列可用后端/当前值或该后端选项（含 auto（当前：<解析值>））；--set <后端> <值|auto> 设置/恢复默认
omakase screenshot     截图 [full|region]（后端由 `omakase sys-backend --list screenshot` 选择）
omakase notify         发通知（后端由 `omakase sys-backend --list notify` 选择；auto 按 notify-send → dunstify 探测）
omakase sys-process    start | stop [--settle] [--match <regex>] -- <命令> [参数...]  后台进程启停
omakase power          shutdown | reboot | bios | suspend | hibernate | logout | lock | screensaver
omakase doctor         只读体检（只报问题；--json 机器可读）；doctor <能力> / doctor plugin <id> 深入探查
```

`omakase --help` 是命令清单的唯一来源（实现形态见 [architecture.md](architecture.md)）。

## 配置

只写 `~/.config/omakase/local.conf`，一行一个 `key=value`；值会被 shell 执行，含空格要加引号：

```ini
ui_font_family="Sarasa UI SC"
screensaver_idle_seconds=600
screensaver_backend=dbus
locker_backend=i3lock
```

键与默认值以 [`defaults/default.conf`](../defaults/default.conf) 为准 —— 壁纸、屏保、锁屏的键都在那儿。
改字体之后跑一次 `omakase ui-theme <主题>` 重新渲染。

自己的主题放 `~/.config/omakase/themes/<名字>/colors.toml`（照抄一份仓库主题改色即可），
和仓库同名就覆盖仓库那份；`omakase ui-theme --list` 会一起列出来。
