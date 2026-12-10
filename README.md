# omakase

X11 桌面工具层：主题、壁纸、屏保、快捷键、字体、音量亮度、截图，都收在**一个命令**后面。
选型是 bspwm + sxhkd + rofi + polybar + dunst + feh；风格参考 Omarchy，但它不是移植 —— 那是 Wayland 的。

三条硬约束：

- **X11 only**。所有入口都在 X 里。
- **从不安装软件**。依赖由你用包管理器装，本项目只判断存在性与可用性（`deps.txt` + `omakase --doctor`）。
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
| 设置菜单（主题 / 壁纸 / 字体 / 开关 / 快捷键 / 关于 / 插件） | `omakase menu` |
| 换主题、换壁纸、换字体 | `omakase ui-theme` · `ui-wallpaper` · `ui-font` |
| 快捷键一览（选中即执行） | `omakase ui-keys` |
| 开关（免打扰、Polybar 悬浮） | `omakase ui-toggle` |
| 立即锁屏 | `omakase ui-screensaver show` |
| 音量 / 亮度 / 截图 | `omakase volume up` · `brightness up` · `screenshot` |
| 关机 / 重启 / 睡眠 / 注销 | `omakase power shutdown` · `reboot` · `bios` · `suspend` · `logout` |
| 通知 / 指示条 / 剪贴板 | `omakase notify` · `osd` · `clipboard` |
| 体检 | `omakase doctor` |

完整清单：`omakase --help`；每个命令的说明：`omakase <命令> --help`。

## 目录

```
bin/         可执行入口：omakase、omakase-plugin、omakase-setup、dwall
lib/         实现：core/（导入/路径/输出/args）、api/（与后端无关的原语）、
             ui-*.sh（功能）、sys-*.sh（系统侧）、引擎（config/plugin/doctor/log/picom/py）
menu/        界面层：ui.sh（选择器/菜单循环）+ menu 入口 + 各页面
services/    systemd unit 与它们拉的常驻脚本
plugins/     可拔插单元：声明 + 静态文件 + 可选实现
defaults/    配置默认值与默认键位片段
themes/      colors/、templates/、render.conf、capture.sh（开发用截图）
vendor/      第三方代码与资源（dynamic-wallpaper 子模块）
tests/       纯 assert 的用例 + 静态检查
deps.txt     依赖清单（doctor 也读它）
```

## 文档

| 文档 | 内容 |
|---|---|
| [docs/architecture.md](docs/architecture.md) | 分层、依赖方向、命令分组、渲染管线、配置与状态 |
| [docs/usage.md](docs/usage.md) | 命令速查、26 个配置键、退出码 |
| [docs/operations.md](docs/operations.md) | systemd 单元、日志、怎么读 doctor、升级与卸载 |
| [docs/extending.md](docs/extending.md) | 加主题 / 开关 / 命令 / 常驻服务 / 插件 |
| [docs/known-issues.md](docs/known-issues.md) | 已知限制与明确的取舍 |
| [plugins/DESIGN.md](plugins/DESIGN.md) · [plugins/README.md](plugins/README.md) | 插件模型与写插件的规则 |

测试：`bash tests/run`；静态检查：`./tests/lint`。

## 许可

本项目（除下列例外）以 MIT 发布，见 [LICENSE](LICENSE)。

**例外**：`bin/dwall` 是 [adi1090x/dynamic-wallpaper](https://github.com/adi1090x/dynamic-wallpaper)
的 `dwall.sh` 修改版，上游 GPL-3.0，因此该文件同样适用 GPL-3.0，全文见
[LICENSE.GPL-3.0](LICENSE.GPL-3.0)；`vendor/dynamic-wallpaper` 子模块整体为 GPL-3.0。

主题配色来自各上游项目，逐套在 `themes/colors/<名字>/colors.toml` 文件头注明来源与许可。
屏保与预览图相关的内联上游片段见 `lib/py/LICENSE.kittytgp`。
