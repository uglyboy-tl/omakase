# 能力层

「能力」是桌面上一件由外部命令完成、将来可能换实现的事：发通知、显示指示条、写剪贴板、
锁屏、换壁纸。调用方只认 `omakase` 子命令，实现藏在 `lib/<能力>/` 里。

## 目录

```
lib/
  notify/     api.sh
  osd/        api.sh
  clipboard/  api.sh
  lock/       api.sh
  wallpaper/  api.sh  preview.sh
```

`lib/` 下的目录表示「一组相关文件」，不强制都是能力（`lib/py/` 是 python 工具）。
能力目录里 `api.sh` 是唯一入口；`preview.sh` 这类辅助脚本跟能力放在一起，供外部按路径调用
（壁纸的 fzf 预览就是 `lib/wallpaper/preview.sh`）。

**一个能力先只有一个 `api.sh`，实现就写在里面。** 真需要第二种实现时，才把它拆成
`api.sh` + `backends/<后端>.sh`（后端函数名 `<能力>_backend`，`api.sh` 每次调用前
source 选中的那个文件）。现在没有任何能力需要这一层。

选择界面**不是**能力目录：它和 rofi 绑得太紧，留在 `lib/selectors.sh` / `lib/show.sh`。

## api.sh 契约

- 能力目录的唯一入口是 `bin/omakase`；`lib/core/path.sh` 不 source 任何一个
- `lib/` 内部要提示用户，一律 `omakase notify [-e]`：不 source 能力目录、也不假设自己跑在谁的进程里。
  `omakase` 在 PATH 是安装前提（`setup` 软链到 `~/.local/bin`），不为它加兜底；
  系统脚本读配置若拿不到输出，就带原因退出，不猜默认值
- 负责：参数解析（`*_cli`）、用法提示、读配置键、挑后端、兜底、失败时怎么告诉用户
- 兜底：notify 没有图形会话时打到 stdout / stderr；osd 选 `none` 时静默返回 0；
  clipboard 没有后端时返回 1
- 退出码有意义：`wall --refresh` 0=已按时段重设、2=还没选过风格、1=失败
- 能力之间不互相 source：`clipboard_cli` 失败时调 `omakase notify -e`，自己去起进程
- 枚举型配置的取值只有一个家：`osd_backend_names` 就在 `osd/api.sh`，`doctor` 调它校验 `osd=…`

## 调用方规则

- 插件：`omakase notify` / `notify -e` / `osd` / `clipboard` / `lock` / `wall`
- 系统内部（`settings/`、`services/`）同样走 CLI，不 source `lib/<能力>/`
- 例外：`select_ui`、`toggles_apply_all`，以及本来就是某个命令的实现体
  （`settings/setting-wallpaper.sh` 就是 `omakase wall` 的正文）
- 依赖方向只能是 `bin/omakase` → `lib/<能力>/api.sh`

## 换一个后端时再做的事

1. 把现有实现从 `api.sh` 挪进 `backends/<后端>.sh`，函数名 `<能力>_backend`
2. `api.sh` 里按顺序 source + 调用，写好没有可用后端时的行为
3. 跑 `bash tests/run` 与 `./tests/lint`；`tests/cap-test.sh` 用 stub 验证选中与兜底

## 不做

- 不预建 `backends/`：一个实现就写在 `api.sh` 里
- 不加 `<能力>_backend` 配置键：现在没有第二种后端要选
- 不重写后端探测：`notify` 的「桌面 → 终端」与 `osd` 的 `dunst → notify-send` 顺序原样保留
- 不做 `clipboard_get`、不做 Wayland 后端
- 不把选择界面、主题渲染、开关塞进能力目录：它们与 rofi / 渲染引擎绑死
