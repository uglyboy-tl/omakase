# 使用

## 安装

前置：X11 会话、systemd user session、`~/.local/bin` 在 PATH 里。

**第 0 步：装依赖。** 清单在 `deps.txt`，按 core / feature / theme 分节；`doctor` 读的也是它。

```bash
# Debian / Arch 各自用包管理器装；下面以 Debian 包名为例
sudo apt install bash coreutils util-linux python3 bspwm sxhkd dunst feh rofi \
                 fzf imagemagick maim xclip x11-utils x11-xserver-utils xdotool \
                 xprintidle bluez ddcutil fontconfig libnotify-bin wireplumber \
                 python3-dbus python3-gi git
```

`ghostty` / `fcitx5` / `alacritty` / `zathura` 等主题目标不在所有发行版的官方源里，
缺了只是那一个应用不渲染颜色，不影响其余功能——所以**不要**把整条清单当一次性任务，
缺哪个补哪个，`omakase doctor` 会告诉你缺什么。

**第 1 步：让 user manager 能看到你的 X 会话**（不做这一步，后面的 unit 全会空转）。
在会话启动脚本里加一行：

```bash
systemctl --user import-environment DISPLAY XAUTHORITY
```

**第 2 步：克隆并安装。**

```bash
git clone <把这里换成你的克隆地址> ~/.local/share/omakase
cd ~/.local/share/omakase
git submodule update --init          # 壁纸图源，装完可 ls vendor/dynamic-wallpaper/images 确认
./setup                              # 建链接、启用 unit、首次渲染（不触发任何重载）
omakase doctor                       # 逐项体检
```

`./setup` 是幂等的，可重复执行。它只做三件事：在用户目录建软链、启用 systemd user unit、
渲染一次主题（不触发任何重载，不会重启你的窗口管理器）。参数：

| 参数 | 作用 |
|---|---|
| `--theme <名字>` | 首次渲染指定主题（默认沿用上次记录的主题） |
| `--dry-run` | 只打印会做什么 |
| `--uninstall` | 撤销安装（见 [operations.md](operations.md)） |

依赖清单在 `deps.txt`，按 core / feature / theme 分节，`doctor` 读的也是它：

```bash
apt install $(awk 'NF && $1 !~ /^#/ {print $1}' deps.txt | tr '\n' ' ')
```

`./setup` 已经把 `defaults/omakase.sxhkd` 软链到 `~/.config/sxhkd/conf.d/`，
框架键位跟着本项目的 `sxhkd.service` 一起加载，不需要手动拷贝。
你的 `~/.config/sxhkd/sxhkdrc` 保持原样即可；注意 `sxhkd.service` 会接管外部启动的 sxhkd，
如果你在 `bspwmrc` 里自己起过 sxhkd，它会由本项目接管（见 operations.md）。

## 装完先做

| 想做的事 | 按什么 |
|---|---|
| 打开设置菜单 | `Super + ;` |
| 换主题（含选择界面） | `omakase theme` |
| 看有哪些快捷键（选中即执行） | `Super + k` |
| 蓝牙菜单 | `Super + b` |
| 应用启动器（状态栏左端） | 点击左端图标 / `omakase plugin run launcher` |
| 电源菜单（状态栏右端） | 点击电源图标 / `omakase plugin run powermenu`（`-c` 危险动作前确认，`-a` 直接开高级项） |
| 状态栏模块 | 定义在各插件目录（第一方清单在 `plugins/polybar.ini`）；在自己的 polybar 配置里一行 `include-file` 指向 `plugins/polybar.ini` 即可（不需要跑 setup）。点击命令走 `omakase plugin run <id>` |
| 高级电源项 | 状态栏电源菜单里的 `󰐦`：内容与顺序由 `powermenu_advanced` 决定（默认 锁定 / 注销 / 返回）。其中「锁定」= 立即拉起屏保（`omakase lock`） |
| 月历（点击状态栏时间） | `omakase plugin run calendar`（实现见 `plugins/calendar/`），方向键翻月、`Ctrl+t` 回到本月 |
| 截图 | `Print`（区域）/ `Shift + Print`（全屏）/ 加 `Ctrl` 为仅复制；由 `screenshot` 插件提供 |
| 音量 / 亮度 | `XF86Audio*` / `XF86MonBrightness*` |

第一次换完主题后，如果某个应用颜色没变，看 `omakase doctor` 的「生成物接线」：
它会把「文件在、但主配置没引用」的情况逐项列出来（例如 bspwm 的 `bspwmrc` 要
`source ~/.config/bspwm/colors.sh`、btop 要在自己的配置里设 `color_theme = "omakase"`）。

## 命令

| 命令 | 说明 |
|---|---|
| `omakase theme [--tui\|--gui] [名]` | 切换主题；不带名字进入选择界面 |
| `omakase list-themes` | 列出主题与是否有预览图 |
| `omakase menu [--tui\|--gui]` | 设置菜单：主题 / 壁纸 / 字体 / 开关 / 快捷键 / 关于 |
| `omakase keys [--all] [--tui\|--gui]` | 快捷键一览，选中即执行；`--all` 列出 sxhkd 全部键位 |
| `omakase wall [风格]` | 切换壁纸风格；`--refresh` 按当前风格重设当前时段图 |
| `omakase font [字体]` | 切换等宽字体（写一份 fontconfig drop-in） |
| `omakase toggle [key [0\|1]]` | 列出 / 翻转 / 设置开关 |
| `omakase shot [region\|full\|copy\|copy-full]` | 截图（保存 + 剪贴板 + 通知） |
| `omakase osd <0-100> <文本>` | 指示条（音量/亮度反馈的通用实现） |
| `omakase clipboard [-t <mime>] <文件\|->` | 写剪贴板（`-` 表示从 stdin 读；后端目前是 xclip） |
| `omakase bluetooth` | 蓝牙菜单 |
| `omakase lock` | 立即拉起屏保（= 电源菜单的「锁定」）。只遮屏、无认证，动键鼠即退出 |
| `omakase screensaver show` · `stop` · `status` | 同上，另加 `stop` 结束、`status` 看空闲与抑制原因 |
| `omakase doctor` | 体检：路径 / 配置 / 依赖 / 会话 / 渲染 / 接线 / 壁纸 / 屏保 / 开关 |
| `omakase version` · `omakase help` | 版本与帮助 |

由 systemd 单元调用的内部子命令（不用手敲）：`session`、`session-watch`、`screensaver`（不带参数 = 常驻）、
`screensaver-dbus`、`sxhkd`、`targets`（安装器用）。

## 配置

默认值在 `defaults/default.conf`，本地覆盖写到 `~/.config/omakase/local.conf`，
只写要改的行即可。值可以用 `~/` 或 `$HOME/` 开头。

生效方式分两类：**渲染类**（`font_*`、`corner_radius`、`terminal`）改完要再跑一次
`omakase theme <当前主题>`；**运行时类**（屏保、亮度、音量、OSD、蓝牙、DPMS）下一次调用
或下一次 unit 启动时生效，改完可以 `systemctl --user restart idle-screensaver` 之类主动刷一次。

| 键 | 默认 | 作用 | 声明方 |
|---|---|---|---|
| `wallpaper_dir` | 空 | 壁纸图源目录；空 = 仓库内的 `vendor/dynamic-wallpaper/images` | 系统 |
| `wallpaper_command` | 空 | 壁纸命令；空 = 仓库内的 `bin/dwall` | 系统 |
| `screensaver_dir` | 空 | 屏保图源；空 = 同 `wallpaper_dir` | 系统 |
| `screensaver_idle_seconds` | 300 | 空闲多少秒后出屏保 | 系统 |
| `screensaver_slide_seconds` | 10 | 屏保单张停留秒数 | 系统 |
| `dpms_off_minutes` | 30 | 熄屏时间；0 = 不改 DPMS | 系统 |
| `x_screensaver` | off | `off` = 关掉 X 自带屏保；`leave` = 不碰用户的设置 | 系统 |
| `session_watch_grace_minutes` | 5 | 会话断开后等多久认定「已注销」 | 系统 |
| `osd` | dunst | 指示条后端：`dunst` / `notify-send` / `none` | 系统 |
| `osd_timeout_ms` | 1500 | 指示条停留毫秒 | 系统 |
| `terminal` | ghostty | 终端偏好；`doctor` 会探测实际可用的那个 | 系统 |
| `corner_radius` | 10 | 圆角半径（rofi 主题渲染用，需与 picom 一致） | 系统 |
| `font_family` | monospace | 界面字体（rofi 主题渲染用） | 系统 |
| `font_size` | 11 | 界面字号 | 系统 |
| `screenshot_dir` | 空 | 截图保存目录；空 = `$XDG_PICTURES_DIR/Screenshots` | screenshot 插件 |
| `volume_step` | 5 | 音量步进（百分比） | volume 插件 |
| `brightness_step` | 5 | 亮度步进（百分比） | brightness 插件 |
| `brightness_cache_seconds` | 30 | DDC/CI 亮度缓存保鲜秒数；0 = 每次读硬件 | brightness 插件 |
| `ddc_display` | 空 | 多显示器时指定 ddcutil 的显示器编号 | brightness 插件 |
| `powermenu_advanced` | `lock,logout,back` | 电源菜单「高级」里有哪几项，按顺序：`lock` `logout` `suspend` `win` `bios` `back`；`win`/`bios` 需要你自己装好 `reboot2win`/`reboot2bios` | powermenu 插件 |
| `bluetooth_scan_seconds` | 10 | 蓝牙菜单里「扫描」持续秒数 | bluetooth 插件 |
| `font_fallback` | 见文件 | 字体回退链，逗号分隔；只用本机已安装的 |
| `capture_output` | 空 | 主题预览截图用的 xrandr 输出名；空则拒绝截图 |
| `capture_mode` | 2560x1440 | 截图用分辨率 |
| `capture_rate` | 120 | 截图用刷新率 |
| `capture_mode_native` | 3440x1440 | 截图后恢复的分辨率 |
| `capture_rate_native` | 120 | 截图后恢复的刷新率 |
| `capture_desktop` | III | 截图时使用的桌面 |

## 不想动真实配置时

把产物与状态改到临时目录，并且不执行任何重载命令：

```bash
OMAKASE_CONFIG_HOME=/tmp/omakase-try/config \
OMAKASE_STATE_HOME=/tmp/omakase-try/state \
OMAKASE_DRY_RUN=1 \
omakase theme nord
```

先在 `/tmp` 里 diff 一遍，再决定要不要真的套用。

## 界面与后端的选择顺序

- 选择界面：有图形会话就用 rofi；`--tui` 或没有图形会话时用 fzf；fzf 不在则回落到 rofi。
- 音量：`wpctl` → `pactl` → `amixer`，取第一个能读出当前音量的。
- 亮度：`ddcutil`（外接屏）→ `brightnessctl` → `xbacklight`（内置屏）。
- 指示条：`dunst`（dunstify）→ `notify-send` → 无，由 `osd` 配置决定。
