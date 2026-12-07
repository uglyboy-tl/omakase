# omakase

面向 X11/Xorg 的系统级桌面工具层：主题、壁纸、屏保、快捷键、字体切换。
风格与组织方式参考 Omarchy，但不是它的移植——它是 Wayland 的，本项目的选型是
bspwm + sxhkd + rofi + dunst + feh。

定位、边界与不做的事见 [docs/background.md](docs/background.md)。

## 能力

| 能力 | 命令 |
|---|---|
| 主题切换（10 套 + 渲染器 + 选择界面） | `omakase theme` |
| 设置菜单（主题 / 壁纸 / 字体 / 开关 / 快捷键 / 关于） | `omakase menu` |
| 壁纸（含按小时轮换） | `omakase wall` |
| 屏保（空闲轮播 + D-Bus 抑制） | `systemctl --user status idle-screensaver` |
| 快捷键一览（选中即执行） | `omakase keys` |
| 终端字体切换 | `omakase font` |
| 开关（免打扰、Polybar 悬浮） | `omakase toggle` |
| 截图 / 音量亮度指示条 / 蓝牙菜单 | `omakase shot` · `omakase osd` · `omakase bluetooth` |
| 体检 | `omakase doctor` |

## 安装

```bash
git clone <repo> ~/.local/share/omakase
cd ~/.local/share/omakase
git submodule update --init
./setup
omakase doctor
```

依赖由使用者自己装，清单在 [`share/deps.txt`](share/deps.txt)，本项目只判断存在性与可用性。
详见 [docs/usage.md](docs/usage.md)。

## 目录

```
bin/         入口：omakase、dwall
lib/         shell 库与 python 小工具
settings/    设置菜单单元：入口、菜单项、会话初始化、开关实现
scripts/     桌面部件：截图、音量/亮度、蓝牙、屏保
share/       只读资源：主题与模板、sxhkd 片段、systemd 单元、默认配置、依赖清单、壁纸图源
tests/       纯 assert 的用例
docs/        文档
setup        安装器
```

## 文档

| 文档 | 内容 |
|---|---|
| [docs/background.md](docs/background.md) | 定位、边界、不做什么 |
| [docs/architecture.md](docs/architecture.md) | 分层、渲染管线、配置与状态 |
| [docs/usage.md](docs/usage.md) | 安装、命令、配置项 |
| [docs/operations.md](docs/operations.md) | systemd 单元、日志、doctor、排错、卸载 |
| [docs/extending.md](docs/extending.md) | 加主题 / 模板 / 开关 / 配置项 / 部件 |
| [docs/known-issues.md](docs/known-issues.md) | 已知限制与明确的取舍 |

测试：`bash tests/run`；静态检查：`./tests/lint`

## 许可

MIT（见 [LICENSE](LICENSE)）。主题配色来自各上游项目，逐套在
`share/themes/colors/<名字>/colors.toml` 文件头注明来源，遵循各自许可。
屏保与预览图相关代码中内联的上游片段，许可见 `lib/LICENSE.kittytgp`。
