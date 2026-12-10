# 运行与排错

## 常驻与定时

单元在 `services/<分组>/`，`omakase-setup` 会把它们平铺装进 `~/.config/systemd/user/`
（systemd 不读子目录，所以 unit 文件名必须唯一）。单元只跑 `omakase sys-*`，不拼路径逻辑。

```bash
systemctl --user list-units 'omakase*' 'sxhkd*' 'idle-screensaver*'
systemctl --user status sxhkd.service
journalctl --user -u omakase-session.service -n 50
```

组与文件的对应关系看目录即可：`services/{sys-session,sys-sxhkd,sys-screensaver,sys-wallpaper}/`。

## 日志

常驻进程与一次性入口都写 `$XDG_STATE_HOME/omakase/logs/<名字>.log` —— systemd journal 收不到
unit 里脚本自己的输出。每个文件超过 256KB 时只留最后 128KB。文件名与命令同名。

## 体检

`omakase doctor` 从头到尾「发现即报」，按段读：

- **路径 / 配置**：仓库根、`local.conf` 是否被读到
- **依赖**：core 缺是 `✗`（核心不可用），feature / theme 缺是 `-`（少一块功能）
- **会话**：`DISPLAY` 有没有进 systemd user 环境、各 unit 是否真在工作
- **渲染声明 / 生成物接线**：产物是否已渲染、签名是否过期、软链是否到位
- **插件**：状态、缺依赖、坏目录、alias 冲突、生成物是否与启用列表一致

有 `✗` 就返回 1。升级后报「生成物来自旧模板/旧版本」，跑一次 `omakase ui-theme <当前主题>`
即可（`OMAKASE_DRY_RUN=1` 只写文件不重载）。

## 升级与卸载

```bash
cd ~/.local/share/omakase
git pull && git submodule update --init
./bin/omakase-setup        # 重链 bin、重装 unit、重渲染；幂等
```

**动了目录结构或 unit 名的版本必须重跑安装器**：已安装的软链会指向旧路径，悬空的 unit
软链会让 systemd 反复重启一个跑不起来的旧命令。升级完 `omakase doctor` 确认一遍。

卸载用 `omakase-setup --uninstall`：删 unit、删链接、还原备份过的原文件、删除带本项目标记的
生成物；`~/.config/omakase/local.conf` 保留。

## 出问题时

先 `omakase doctor`，再看对应日志。几个典型：

- **键位全失效** → `systemctl --user status sxhkd`、`omakase ui-keys`、`ls ~/.config/sxhkd/conf.d/`
  有没有悬空软链
- **主题没生效** → 渲染是按应用门控的，那个应用装了没；再看 `logs/theme.log`
- **音量/亮度没反应** → 手跑 `omakase volume up` / `omakase brightness get` 看报错；
  外接屏调光需要 i2c 组权限
- **登录后没壁纸** → 图源 submodule 初始化了没；`omakase ui-wallpaper --current`
- **菜单/快捷键一览打不开** → doctor 的「生成物接线」：rofi 的 rasi 渲染了没
