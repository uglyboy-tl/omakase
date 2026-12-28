# omakase

X11 桌面工具层：主题、壁纸、屏保、快捷键、字体、音量亮度、截图，都收在**一个命令**后面。
**不绑定窗口管理器**：默认 bspwm + polybar + dunst + feh，这些都是可换的实现，
层本身只管 X11。GUI 菜单固定用 **rofi**（必备依赖，参数与主题直接按 rofi 设计）；
终端里的 TUI 菜单用 fzf，两者分工不冲突。风格参考 Omarchy，但它不是移植 —— 那是 Wayland 的。

三条硬约束：

- **X11 only**。所有入口都在 X 里。
- **从不安装软件**。依赖由你用包管理器装，本项目只判断存在性与可用性（`omakase doctor`）。
- **不写回仓库**。产物进 `$XDG_CONFIG_HOME`，状态进 `$XDG_STATE_HOME`，仓库永远只读。

## 装

```bash
git clone <repo> ~/.local/share/omakase
cd ~/.local/share/omakase
git submodule update --init      # 必需：壁纸图源
./bin/omakase-setup              # 幂等，可重复执行
omakase doctor                    # 逐项体检
```

## 常用命令

| 做什么 | 命令 |
|---|---|
| 设置菜单（外观 / 设备与连接 / 系统 / 插件 / 开关 / 关于） | `omakase menu` |
| 换主题、动态壁纸、换字体 | `omakase ui-theme` · `ui-wallpaper` · `ui-font [--scope interface|terminal]` |
| 快捷键一览（选中即执行） | `omakase ui-keys` |
| 开关（夜间色温、触控板、屏幕常亮、蓝牙/Wi-Fi） | `omakase plugin toggle` |
| 立即锁屏 | `omakase power lock`（无锁屏后端时退回内置屏保遮屏） |
| 音量 / 亮度 / 截图 | `omakase volume up` · `brightness up` · `screenshot` |
| 关机 / 重启 / 睡眠 / 注销 | `omakase power shutdown` · `reboot` · `bios` · `suspend` · `logout` |
| 后台进程启停 | `omakase sys-process start` · `stop`（`--match` 用命令行正则） |
| 通知 / 指示条 | `omakase notify`（`--osd` 是指示条） |
| 后端选择（通知 / 音量 / 亮度 / 截图 / 壁纸 / 屏保 / 锁屏） | `omakase sys-backend` · 系统菜单 → 后端 |
| 系统页后端配置 | `omakase menu system`（选中即写；选 `auto（当前：…）` 恢复默认） |
| 体检 | `omakase doctor` |

完整清单：`omakase --help`；每个命令的说明：`omakase <命令> --help`。

## 目录

```
bin/         可执行入口：omakase、omakase-setup
lib/         实现：core/（导入/路径/输出/args）、sys/（系统能力后端，无后缀前缀）、
             api/（公开命令 CLI 薄封装与原语）、ui-*.sh（界面功能）、引擎（config/plugin/doctor/log/python）
menu/        界面层：page.sh（页面流程与查看包装）+ ui.sh（界面后端接口）+ backends/（rofi、fzf 适配器）+ layout.sh（页面表）+ menu 入口 + 各页面 + python/（菜单专用引擎）
services/    systemd unit 与它们拉的常驻脚本
plugins/     可拔插单元：声明 + 静态文件 + 可选实现
defaults/    配置默认值与默认键位片段
themes/      主题数据：<名字>/colors.toml + preview.jpg，以及 render.py（纯渲染引擎）
tools/       开发工具：capture.sh（生成主题预览图，机器相关参数在 capture.conf）
vendor/      第三方代码与资源（dynamic-wallpaper 子模块）
tests/       纯 assert 的用例 + 静态检查
```

## 文档

| 文档 | 内容 |
|---|---|
| [docs/architecture.md](docs/architecture.md) | 分层、系统能力层 `sys-*` 规范、依赖方向、命令分组与退出码、渲染管线、配置与状态 |
| [docs/usage.md](docs/usage.md) | 命令速查、配置键 |
| [docs/operations.md](docs/operations.md) | systemd 单元、日志、怎么读 doctor、升级与卸载 |
| [docs/extending.md](docs/extending.md) | 加主题 / 开关 / 命令 / 常驻服务 / 插件 |
| [docs/known-issues.md](docs/known-issues.md) | 已知限制与明确的取舍 |
| [lib/plugin/DESIGN.md](lib/plugin/DESIGN.md) · [plugins/README.md](plugins/README.md) | 插件模型、引擎内部边界与写插件的规则 |

开发环境、检查与跑法：见 [AGENTS.md](AGENTS.md)。测试分层与性能护栏见 [tests/README.md](tests/README.md)。

## 许可

本项目以 MIT 发布，见 [LICENSE](LICENSE)。

`vendor/dynamic-wallpaper` 是 git submodule，只供动态壁纸读取；它的许可与内容随上游仓库，不在本仓库的分发范围内。

主题配色来自各上游项目，逐套在 `themes/<名字>/colors.toml` 文件头注明来源与许可。
预览脚本 `menu/backends/fzf/fzf-preview.sh` 来自 junegunn/fzf（MIT），全文见 `menu/backends/fzf/LICENSE.fzf`。
