"""假 rofi / fzf：把「用户选了什么」变成可断言的输入。

rofi 的协议细节（日志格式、`\\0icon\\x1f` 元数据、Esc 的退出码）只维护在这里；
新用例别自己再写一份 stub。
"""

from __future__ import annotations

import shlex
from collections.abc import Sequence
from pathlib import Path

from support.omakase import Sandbox


def _emit_line() -> str:
    # rofi 的 icon 协议把 `\0icon\x1f<路径>` 拼在行尾，真实 rofi 选中时只回前半截。
    # NUL 存不进 bash 变量（命令替换会丢掉并告警），所以先 tr 再按 "icon\x1f" 切。
    return "printf '%s\\n' \"$line\" | tr -d '\\000' | sed -e \"s/icon$(printf '\\x1f').*//\""


def fake_rofi(
    box: Sandbox,
    *,
    answers: Sequence[str] | None = None,
    pick: int | str | None = None,
    picks: Sequence[int | str | None] | None = None,
    empty_cancels: bool = False,
) -> Path:
    """在沙盒 PATH 里装一个假 rofi，返回「最后一次候选行」的路径。

    - `answers=[...]`：按顺序直接返回这些行（用完一直重复最后一个）
      默认空串就当「选中了空行」返回；`empty_cancels=True` 时空串按 Esc 处理
    - `pick=2`：从收到的候选里选第 2 行（0 起），**之后**的调用按 Esc（让菜单循环自己收尾）
    - `pick="蓝牙"`：选第一条包含它的候选行（候选可能来自 defaults，比行号稳）
    - `picks=[...]`：按调用次数依次使用 pick 规则，None / 用完后按 Esc
    - 都不给：每次按 Esc
    """
    items = box.home / "rofi.items"
    counter = box.home / "rofi.count"
    queue = box.home / "rofi.answers"
    body = [
        f'out="{items}"',
        f"n=$(cat {counter} 2> /dev/null || printf 0)",
        f"printf '%s\\n' \"$((n + 1))\" > {counter}",
        f"printf 'rofi %s\\n' \"$*\" >> {box.calls}",
        f'cat | tee "{items}.$((n + 1))" > "$out"',
    ]

    if answers is not None:
        queue.write_text("\n".join(answers) + "\n")
        body += [
            # 队列用完就一直重复最后一行（有些菜单会在同一个弹窗里连问几次）
            f'line=$(sed -n "$((n + 1))p" {queue})',
            f'[ -n "$line" ] || line=$(tail -n1 {queue})',
            *(['[ -n "$line" ] || exit 1'] if empty_cancels else []),
            "printf '%s\\n' \"$line\"",
        ]
    elif picks is not None:
        for idx, item in enumerate(picks):
            cond = f'[ "$n" -eq {idx} ]'
            body.append(f"{cond} && {{")
            if item is None:
                body.append("exit 1")
            elif isinstance(item, str):
                body.append(f'line=$(grep -a -F -- {shlex.quote(item)} "$out" | head -n1)')
                body.append(_emit_line())
                body.append("exit 0")
            else:
                body.append(f'line=$(sed -n "{item + 1}p" "$out")')
                body.append(_emit_line())
                body.append("exit 0")
            body.append("}")
        body.append("exit 1")
    elif pick is not None:
        body.append('[ "$n" -gt 0 ] && exit 1')
        if isinstance(pick, str):
            body.append(f'line=$(grep -a -F -- {shlex.quote(pick)} "$out" | head -n1)')
        else:
            body.append(f'line=$(sed -n "{pick + 1}p" "$out")')
        body.append(_emit_line())
    else:
        body.append("exit 1")

    (box.bin / "rofi").write_text("#!/usr/bin/env bash\n" + "\n".join(body) + "\n")
    (box.bin / "rofi").chmod(0o755)
    return items
