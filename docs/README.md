# 文档

先读 [background.md](background.md)：它说明这个项目要做什么、不做什么，其余文档都从它展开。

| 文档 | 回答什么问题 |
|---|---|
| [background.md](background.md) | 这是什么、为什么存在、边界在哪 |
| [architecture.md](architecture.md) | 代码怎么分层、主题怎么渲染、配置与状态放在哪 |
| [capabilities.md](capabilities.md) | 「能力」（通知 / 指示条 / 剪贴板 / 锁屏 / 壁纸）怎么拆目录、后端契约是什么、调用方只能走哪些命令 |
| [usage.md](usage.md) | 怎么装、有哪些命令、有哪些配置项 |
| [operations.md](operations.md) | systemd 单元、日志、`doctor` 怎么读、出问题怎么查、怎么卸载 |
| [extending.md](extending.md) | 加一套主题、一个模板、一个开关、一个配置项、一个桌面部件 |
| [known-issues.md](known-issues.md) | 已知限制：改不了的外部机制、运行时副作用、备份与卸载的边界 |

跑测试：`bash tests/run`；静态检查：`./tests/lint`。
