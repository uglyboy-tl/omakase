# lib/core

框架底座：所有脚本共用的最小能力（导入、参数、路径、日志、输出）。
不是业务实现，也不随业务需求变化。

## 来源

主体取自 [bashlet](https://github.com/uglyboy/bashlet)，按本项目需要裁剪：

- `lib/std/` —— array、cache、console、import、path
- `lib/core/` —— args、usage

逻辑与上游一致；格式（tab → 2 空格）与中文错误串不同。

## 改动规则

与 `lib/` 其余部分相反：

- **其余代码**：按项目需要改，改完跑 `shfmt`
- **这里**：先看上游有没有对应改动，有就照抄，没有就不动。
  **不跑 `shfmt`**——重排会破坏与上游的逐行对照

新增能力一律加在 `lib/`，不进 `core/`。

## 消费方式

入口 `source lib/core/import.sh`，之后：

```bash
import core/args core/path log    # core/ 下的模块带前缀
import api/notify                 # 其余相对 lib/
```

不要绕开 `import` 直接 `source`：去重与 Bash 版本检查都在那里。
