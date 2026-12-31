# lib/sys 规范

`lib/sys/` 是纯内部能力层，封装外部工具与系统动作，供 `lib/api/`、`lib/doctor/` 和其他 `lib/sys/` 使用。

- 可直接提供面向外部调用方的 `sys-*` CLI（`sys-session` / `sys-sxhkd` / `sys-backend` / `sys-process` / `sys-screensaver` 等）：这是能力本体的命令行入口，留在 `lib/sys/`，不做用户向的交互界面或业务组合（`sys-session` 的会话编排例外）。
- `lib/sys/` 内只 import `core/`、`config/`、`sys/` 与核心 `log`（边界测试守着）；不依赖 `api/`、`ui-*`、`theme/`、`plugin/`、`doctor/`、`menu/`、`plugins/`、`services/`；`sys-*` 命令入口（如 `sys-session`）例外可调用上层编排。
- 一个能力一个文件：`lib/sys/<component>.sh`；单文件，不建子目录。常驻服务可用同目录单个 `<component>_service.py`。
- 通过 `import` 加载；配置在动作调用时读取，不在 `import` 时 fork。

## 对外函数

```bash
sys_<component>_backend_available
sys_<component>_backend_choices
sys_<component>_backend_resolve <value>
sys_<component>_backend_doctor
sys_<component>_backend_<action> [args...]
```

- `available`：无参数，0/1，判断组件整体是否可提供服务；成功/失败结果写 `REPLY` / 模块状态或 `*_ERROR`。无兜底组件可直接复用 auto 检测；有兜底组件恒返回 0（或只检查前置门控，不判后端，如 locker 检查自己的屏保服务）。
- `choices`：输出可用具体后端，不含 `auto`；只有可关闭能力才含 `none`。
- `resolve <value>`：校验配置值并选择后端，结果写 `REPLY`；非法值报错返回 1；不可用值回退 `auto`。配置查询只用静态可用性，不依赖运行态。
- `doctor`：深度只读诊断，输出 TSV，始终返回 0。
- 动作函数：位置参数，不解析选项，调用方不传后端名；成功不写人类可读 stdout，结果写 `REPLY` 或模块变量；失败返回非 0，不 `exit`。失败原因用模块前缀变量（如 `VOLUME_ERROR`）保存在 sys 内。**与 api 一一绑定、只供对应 api 调用的 sys 动作不直接写 stderr**：由 `lib/api/` 作为唯一输出点把错误写到 stderr（必要时调 `notify` 给更明显的框架性错误提示）。供 `sys-backend` / `doctor` / 多个调用方共用的能力（`resolve`、后端探测、独立 `sys-*` CLI）可以直接把诊断写到 stderr，由调用方决定是否重定向；异步后台失败（如 ddcutil 子 shell）也允许写 stderr，因为错误无法回传。后端特定的能力回退、提示文案或取消语义也由动作写模块变量（如 `*_NOTE`）或转换为返回值，API 不判断具体后端 id、不拼后端能力相关文案。不共享 `REQUIRES_*` 这类通用全局变量。

## 后端选择与 auto

接口契约是重点，下面提到的 `_available` / `_usable` / `_auto`、memo、三态返回码和循环模板是**实现参考**，不是必须照搬的结构。按组件复杂度裁剪：没有运行态判断就不写 `_usable`；只调用一次就不加 memo；没有失败分支就不写 `*_AUTO_OK` / `any_available`。

核心是把「静态存在」「运行态可用」「运行时选择」「动作失败」分开。

### 1. 静态可用性与运行态可用性

- 静态判断（`_available`、`choices`、`resolve`）只回答「命令/环境是否具备」，供配置查询与候选项枚举使用；不依赖运行态。
- 运行态判断（`_usable` 或直接内联）只用于 `auto` / 动作选择：轻量、只读、有界，不改配置、不写持久状态、不启动服务、不需要 root 或交互；每个后端一次探测，慢探测可走已有 TTL 缓存。
- 只有确实需要区分「已安装但运行态不可用」时，才用三态返回码 `0/1/2`；否则直接 0/1。

### 2. 运行时选择

- 优先级固定：配置值（合法且非 `auto`）先试，失败后按 `<COMPONENT>_BACKEND_CANDIDATES` 顺序找第一个可用后端；候选顺序即偏好顺序，最低兜底放最后。
- **有最低兜底时，兜底是最后手段，不是默认选项**；`auto` 必须先尝试可用真实工具，全部不可用才落到兜底。
- 成功写 `REPLY` 和模块结果变量并返回 0。候选/配置值的写法可以简单直接，不必复制复杂模板。
- 同一进程可能重复调用且选择有成本时才做 memo（如 `_<COMPONENT>_BACKEND_AUTO_DONE/RESULT`）；只在当前 shell 进程内有效，不跨进程缓存，不用 `lib/core/cache.sh` 缓存选择结果。
- 未注册 `capabilities.conf`（无配置域）的组件跳过配置分支、`choices`、`resolve`，直接从候选/运行态选择。

### 3. 先判断组件有没有最低兜底

迁移或新增组件时先回答：**所有候选都失败时，是否还有恒可用的保底后端？** 这决定整体可用性语义，不要照搬另一种模板。

| 情况 | auto/选择 | 组件级 `available` | 错误处理 |
| --- | --- | --- | --- |
| 无最低兜底（如 `volume` / `brightness` / `notify`） | 可能失败；需要时用三态区分「缺候选」和「已装但都不可用」 | 复用 auto 检测，返回其状态 | auto 写不可用原因；动作失败再写动作错误 |
| 有最低兜底（如 `screenshot` 的 `builtin`、`locker` 的 `none`） | 不会失败：兜底放候选末尾且恒可用，删掉失败分支和多余状态 | 不判后端；可恒返回 0，或只检查前置门控（如 locker 只检查自己的屏保服务） | 只在动作执行阶段失败时写 `*_ERROR` |

- 有兜底时，`available` 不应有后端选择副作用；具体后端推迟到动作执行前选择。兜底为 none 时动作不响应：返回 0，结果为空或明确的 `REPLY=none`，只读状态查询也不要报错。
- 动作执行阶段失败**不静默回退**到下一个后端，而是设置 `*_ERROR` 并返回 1，由 doctor 解释原因。

### 4. auto 逻辑参考

`_usable` 只是静态可用或没有运行态分支时，直接 `available "$b" || continue`，不需要 `rc`、`any_available` 或三态。有运行态三态时，循环记录 `rc`，仅 `rc=2` 计入 `any_available`。

```text
configured = 配置值（合法且非 auto 时作为候选列表前缀；配置值失败后不在候选中重复试）
for b in [configured] + <COMPONENT>_BACKEND_CANDIDATES:
    若 b 可用：REPLY = b，写模块状态，return 0
无兜底且全部失败：写 *_ERROR（区分缺候选/已装但不可用），return 1
有兜底：循环必然命中兜底，直接 return 0
```

## 无后端选择的组件

只有一个实现、没有可切换后端或配置域的组件（如 `logout`、`sxhkd`）不套用候选选择模型：

- 不注册 `capabilities.conf`，不提供 `choices` / `resolve`。
- 不写按后端筛选的 `_<component>_backend_available`、`_usable`、`_auto` 和 memo。
- 至少提供三个函数：
  - `sys_<component>_available`：无参数，直接检查运行前提（命令、环境变量、会话等），返回 0/1；失败写 `<COMPONENT>_ERROR` 说明原因。API 入口先调它快速失败。
  - `sys_<component>_doctor`：深度只读诊断，输出 TSV（`check` 行），始终返回 0。
  - 具体动作 `sys_<component>_<action>`：位置参数，不解析选项；成功不写 stdout，失败返回 1 并写 `<COMPONENT>_ERROR`；需要 CLI 的既有 `sys-*` 例外在入口处解析参数后调用动作。
- 其他模块需要的只读辅助函数也统一用 `sys_<component>_*` 前缀（如 `sys_sxhkd_conf_files`）。
- 将来真的出现多个实现或用户可配置选择时，再迁移到「后端选择与 auto」模型，不要提前加空壳。

例如 `sys/logout.sh` 只有 `sys_logout_available`、`sys_logout_doctor`、`sys_logout_run`。

## doctor 与单后端探活

对外 `sys_<component>_backend_doctor` 遍历全部候选 `X_BACKEND_CANDIDATES`，逐个调用私有探活函数：

```bash
_<component>_backend_doctor <backend>
```

- 对每个候选做深度只读探活（复用该组件已有的 `_available` / `_usable`，读状态、查服务或权限等），输出一个或多个 `check` 行；不重新实现命令存在性判断。
- 候选未安装或当前不可用输出 `note`；能力整体不可用由 doctor 层调 `available` 判定，不在这里报 `bad` 以外的全局错误。
- 只读，不写配置或状态，始终返回 0。

## 能力声明

`lib/sys/capabilities.conf` 每行：

```text
component|label|config_key
```

- `component`：实现文件、函数前缀，也是 `omakase sys-backend --list <component>` / `--set <component> <值>` 的后端名。
- `config_key`：配置键，允许与 `component` 不同名以兼容历史配置。
- 默认值为 `auto`；候选顺序即 `auto` 优先级，最低兜底后端放最后；后端 id 用小写字母、数字、下划线和连字符。

## 如何调用

```bash
import sys/volume

sys_volume_backend_available || return 1
sys_volume_backend_step up 5
printf '%s\n' "$VOLUME_STATE"
```

- 动作直接在当前 shell 调用，不要放进 `$(...)`，否则 `REPLY` 和模块变量会留在子进程。
- 模块外只调用公开的 `sys_<component>_backend_*`，不调用私有的 `_<component>_*`。
- 泛型调用方按组件名动态调用：

```bash
import "sys/$component"
"sys_${component}_backend_choices"
"sys_${component}_backend_resolve" "$value"
out="$REPLY"
"sys_${component}_backend_doctor"
```
