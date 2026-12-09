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
| 屏保（空闲轮播 + D-Bus 抑制） | `omakase screensaver`（unit 管）；`omakase lock` 立即拉起 |
| 快捷键一览（选中即执行） | `omakase keys` |
| 终端字体切换 | `omakase font` |
| 开关（免打扰、Polybar 悬浮） | `omakase toggle` |
| 截图 / 音量亮度指示条 / 蓝牙菜单 | `omakase shot` · `omakase osd <0-100> <文本>` · `omakase bluetooth` |
| 体检 | `omakase doctor` |

## 安装

```bash
git clone <repo> ~/.local/share/omakase
cd ~/.local/share/omakase
git submodule update --init   # 必需：壁纸图源（vendor/dynamic-wallpaper/images）
./setup
omakase doctor
```

**子模块必须初始化**：`vendor/dynamic-wallpaper` 是壁纸图源，不初始化的话 `omakase wall`
与屏保没有图可显示（其余功能不受影响）。装完可以用 `ls vendor/dynamic-wallpaper/images` 确认。

依赖由使用者自己装，清单在 [`deps.txt`](deps.txt)，本项目只判断存在性与可用性。
详见 [docs/usage.md](docs/usage.md)。

## 目录

```
bin/         入口：omakase、dwall（由 setup 软链到 ~/.local/bin）
lib/         代码层：core/（import、path）与各功能库；lib/py/ 是 python 小工具
plugins/     可插拔能力：一个目录一个插件（声明 + 实现 + 模块/键位/模板）
services/    常驻功能：一个目录一组 unit + 它跑的脚本
settings/    设置界面：入口、菜单项、开关实现（会话初始化在 services/session/）
themes/      主题引擎的资源：colors/、templates/、render.conf、capture.sh
defaults/    配置默认值（default.conf）与默认键位片段（omakase.sxhkd）
vendor/      第三方：dynamic-wallpaper 子模块（壁纸图源）
deps.txt     依赖清单（doctor 也读它）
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
| [plugins/DESIGN.md](plugins/DESIGN.md) | 插件模型、`plugin.conf` 字段语义、依赖边界 |
| [plugins/README.md](plugins/README.md) | 插件的目录约定、装配方式、命令 |
| [docs/known-issues.md](docs/known-issues.md) | 已知限制与明确的取舍 |

测试：`bash tests/run`；静态检查：`./tests/lint`

## 许可

本项目（除下列例外）以 MIT 发布，见 [LICENSE](LICENSE)。

**例外**：`bin/dwall` 是 [adi1090x/dynamic-wallpaper](https://github.com/adi1090x/dynamic-wallpaper)
的 `dwall.sh` 的修改版，上游以 **GPL-3.0** 发布，因此该文件也适用 GPL-3.0，全文见
[LICENSE.GPL-3.0](LICENSE.GPL-3.0)。`vendor/dynamic-wallpaper` 子模块整体同样为 GPL-3.0。

主题配色来自各上游项目，逐套在 `themes/colors/<名字>/colors.toml` 文件头注明来源，遵循各自许可。
屏保与预览图相关代码中内联的上游片段，许可见 `lib/py/LICENSE.kittytgp`。
