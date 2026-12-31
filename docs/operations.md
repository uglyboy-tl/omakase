# 运行与排错

## 单元

unit 在 `services/<分组>/`，安装器平铺进 `~/.config/systemd/user/`（systemd 不读子目录，文件名必须唯一）：

`omakase-session.service`（会话初始化）、`omakase-session-watch.service`（X 重建后重跑，仅 linger 时需要）、
`omakase-screensaver.service`（`org.freedesktop.ScreenSaver`）、`omakase-sxhkd.service`、
`omakase-wallpaper.timer`（整点换图，触发同名 service）。

unit 里只出现 `omakase` 命令，不出现脚本路径。屏保服务启动前问 `power screensaver --needed`，
系统上已有屏保就让位，自己保持 inactive。

```bash
systemctl --user list-units 'omakase*'
journalctl --user -u omakase-session.service -n 50
```

## 日志

`$XDG_STATE_HOME/omakase/logs/<名字>.log`；单文件超过 256KB 只留最后 128KB。

## 体检

`omakase doctor` 按功能做只读体检：可用即停，只输出有问题的项（`✗` error / `-` warn）及其提示（`→`），
末尾给总览；全部正常只输出「体检：未发现问题」。有 error 返回 1，只有 warn 返回 0。
`--json` 输出同一份结果的结构化结构：`mode` / `ok` / `counts` / `items[]`（每项为 `id` / `level` /
`domain` / `target` / `message`，有建议时带 `hint`），适合脚本判断；`id` 是稳定类别标识，同一 id 可对应多条项。
需要深入原因时探查指定目标：`omakase doctor <能力>`（一次检查该能力的全部候选后端，如 `omakase doctor volume`）
或 `omakase doctor plugin <插件 id>`；`--json` 输出 `steps[]` 因果链，有 error 返回 1。

## 升级与卸载

```bash
git pull && git submodule update --init   # 动态图源可选
./bin/omakase-setup      # 幂等；动过目录或 unit 名就必须重跑
```

`omakase-setup --uninstall` 删 unit、软链、备份和生成物，保留 `local.conf`。

## 出问题时

先 `omakase doctor`，再看日志：

- 键位失效 → `systemctl --user status omakase-sxhkd`、`omakase ui-keys`
- 主题没生效 → 应用装了没（渲染按应用门控）、`logs/theme.log`
- 音量 / 亮度没反应 → 手跑 `omakase volume up`；外接屏调光要 i2c 权限
- 没壁纸 → submodule 初始化了没、`omakase ui-wallpaper --current`
- 屏保 / 锁屏没反应 → `omakase power screensaver --status`
