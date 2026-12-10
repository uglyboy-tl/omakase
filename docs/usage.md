# 使用

## 安装

```bash
git clone <repo> ~/.local/share/omakase
cd ~/.local/share/omakase
git submodule update --init      # 必需：壁纸图源
./bin/omakase-setup              # 幂等；--dry-run 只看会做什么
omakase doctor                    # 逐项体检
```

安装器只做三件事：把 `bin/` 的可执行链到 `~/.local/bin`、把 `services/` 的 unit 装进 systemd
并启动、首次渲染主题。它不装依赖，也不覆盖你的配置文件（覆盖前会备份）。
撤销用 `omakase-setup --uninstall`。

依赖由你自己装，清单在 [`deps.txt`](../deps.txt)，只判断存在性。
缺 feature 只少一块功能；`omakase doctor deps --missing` 给出机器可读的缺口。

## 日常

```
omakase menu            设置菜单（主题 / 壁纸 / 字体 / 开关 / 快捷键 / 关于 / 插件）
omakase ui-theme        换主题；--list 看有哪些，--current 看当前
omakase ui-wallpaper    换壁纸风格（每小时图由 timer 自动轮换）
omakase ui-keys         快捷键一览，选中即执行
omakase power lock      锁屏（= ui-screensaver show）；power {shutdown|reboot|bios|suspend|hibernate|logout}
omakase doctor          出问题先跑这个
```

`omakase --help` 是命令清单的唯一来源；`omakase <命令> --help` 看单个命令的选项。
所有 `ui-*` 的查询选项一致：`--list` / `--current` / `--preview <名>`，不带参数就是开选择界面。

退出码只有三种：0 成功、1 用法或参数错误、2 语义结果（"还没选过壁纸风格"）。

## 配置

用户只写 `~/.config/omakase/local.conf`，一行一个 `key=value`，只写要改的键：

```ini
# 例：字体链、指示条停留时长、自动熄屏
font_family=Maple Mono Normal CN
osd_timeout_ms=2000
dpms_off_minutes=20
```

**键清单以 [`defaults/default.conf`](../defaults/default.conf) 为准**（那儿每个键都带注释与默认值）。
值支持 `~/` 与 `$HOME/` 前缀；逗号分隔的值在加载时就规整好。

覆盖背景色、圆角、字体这类东西会渲染进主题模板 —— 改完跑一次 `omakase ui-theme <主题>`。

换壁纸后端改 `wallpaper_command`：写预设（`@feh` `@gnome` `@xfce` `@kde` `@lxde` 等），
或直接写命令（`{img}` 原样代入，不写则追加到末尾）。预设清单与默认值见
[`defaults/default.conf`](../defaults/default.conf)；`omakase-setup` 会自动填一次。

常驻后端（swaybg / hyprpaper）不适用：刷新由 oneshot unit 触发，后台进程会被连带清理。
