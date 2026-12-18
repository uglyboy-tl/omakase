# 使用

## 安装

```bash
git clone <repo> ~/.local/share/omakase && cd "$_"
git submodule update --init   # 壁纸图源
./bin/omakase-setup           # 幂等；--dry-run 只看会做什么
omakase doctor
```

安装器只链 `bin/`、装 unit 并启动、首次渲染主题；不装依赖，不覆盖文件（覆盖前备份）。
依赖声明由各组件自己提供（核心在 [`lib/requires.conf`](../lib/requires.conf)，功能/插件/壁纸/渲染/屏保从各自声明读取）；`omakase doctor deps --missing` 列缺口。

## 命令

```
omakase menu           设置菜单
omakase ui-theme       换主题      --list / --current / --preview <名|all>（all 为保留值）
omakase ui-wallpaper   换壁纸风格  --refresh 按当前时段重设；--choices 列出 wallpaper_command 可选后端
omakase ui-font       换字体（--scope interface|terminal，默认 interface）
omakase ui-keys        快捷键一览
omakase config set     写配置到 local.conf（<键> <值>；值等于默认值时删掉该行，只允许 defaults 已声明的键）
omakase config reset   删除 local.conf 里的配置行，恢复默认值
omakase screenshot     截图 [full|region]；--choices 列出 screenshot_tool 可选后端
omakase notify         发通知；--choices 列出 osd 可选后端
omakase process        start | stop [--settle] [--match <regex>] -- <命令> [参数...]  后台进程启停
omakase power          shutdown | reboot | bios | suspend | hibernate | logout | lock | screensaver
omakase doctor         体检诊断（--verbose 展开全部；--json 机器可读；deps / artifacts 子命令）
```

`omakase --help` 是命令清单的唯一来源（退出码约定见 [architecture.md](architecture.md)「命令」）。

## 配置

只写 `~/.config/omakase/local.conf`，一行一个 `key=value`；值会被 shell 执行，含空格要加引号：

```ini
ui_font_family="Sarasa UI SC"
screensaver_idle_seconds=600
locker_command=@i3lock
```

键与默认值以 [`defaults/default.conf`](../defaults/default.conf) 为准 —— 壁纸、屏保、锁屏的键都在那儿。
改字体之后跑一次 `omakase ui-theme <主题>` 重新渲染。

自己的主题放 `~/.config/omakase/themes/colors/<名字>/colors.toml`（照抄一份仓库主题改色即可），
和仓库同名就覆盖仓库那份；`omakase ui-theme --list` 会一起列出来。
