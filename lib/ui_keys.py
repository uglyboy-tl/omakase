#!/usr/bin/env python3
# 快捷键相关的单进程工具，三种模式：
#   ui_keys.py <sxhkdrc...>   -> 展开后的 "文件<TAB>键位<TAB>命令"（doctor / 单测用）
#   ui_keys.py --rows [--all] -> 读 _KEYS_META 元数据，输出 ui-keys 的 "键位<TAB>描述<TAB>命令"
#   ui_keys.py --align        -> 读 stdin 的 TSV，按显示宽度补齐前两列（TUI 用）
import itertools
import os
import sys


def split_top_commas(text):
    parts, depth, cur = [], 0, []
    for ch in text:
        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
        if ch == "," and depth == 0:
            parts.append("".join(cur))
            cur = []
        else:
            cur.append(ch)
    parts.append("".join(cur))
    return parts


def expand_alt(part):
    if part == "_":  # sxhkd 中 _ 表示空
        return [""]
    # 不用 re：import re 要 ~6ms，这里只需要两种整段匹配
    if part.count("-") == 1:
        left, right = part.split("-")
        if left.isdecimal() and right.isdecimal():
            return [str(x) for x in range(int(left), int(right) + 1)]
    # 原 `(.)-(.)`：除换行外的任意单字符 + - + 任意单字符
    if len(part) == 3 and part[1] == "-" and "\n" not in (part[0], part[2]):
        return [chr(x) for x in range(ord(part[0]), ord(part[2]) + 1)]
    return [part]


def parse(text):
    """返回 (segments, groups)。segments 元素为 ('lit', 文本) 或 ('grp', 组号)。"""
    segs, groups = [], []
    i, lit = 0, []
    while i < len(text):
        if text[i] != "{":
            lit.append(text[i])
            i += 1
            continue
        if lit:
            segs.append(("lit", "".join(lit)))
            lit = []
        depth, j = 1, i + 1
        while j < len(text) and depth:
            if text[j] == "{":
                depth += 1
            elif text[j] == "}":
                depth -= 1
            j += 1
        alts = []
        for part in split_top_commas(text[i + 1 : j - 1]):
            alts.extend(expand_alt(part))
        groups.append(alts)
        segs.append(("grp", len(groups) - 1))
        i = j
    if lit:
        segs.append(("lit", "".join(lit)))
    return segs, groups


def render(segs, groups, picks):
    out = []
    for kind, value in segs:
        if kind == "lit":
            out.append(value)
        else:
            alts = groups[value]
            out.append(alts[picks[value] % len(alts)])
    return "".join(out)


def iter_entries(lines):
    """sxhkdrc 是「键位行 + 缩进的命令行 + 空行分隔」，逐条吐 (键位, 命令)。"""
    key, cmds = None, []
    for line in lines:
        stripped = line.strip()
        if line[:1] in ("\t", " ") and stripped:
            if key is not None:
                cmds.append(stripped)
            continue
        if stripped and not stripped.startswith("#"):
            if key is not None:
                yield key, cmds
            key, cmds = stripped, []
            continue
        if not stripped and key is not None:
            yield key, cmds
            key, cmds = None, []
    if key is not None:
        yield key, cmds


def expand(key, command):
    key_segs, key_groups = parse(key)
    cmd_segs, cmd_groups = parse(command)
    total = len(key_groups)
    for combo in itertools.product(*(range(len(g)) for g in key_groups)):
        # 命令的组比键位少时，后面的组沿用最后一个值
        picks = [combo[min(j, total - 1)] if total else 0 for j in range(len(cmd_groups))]
        yield render(key_segs, key_groups, combo), render(cmd_segs, cmd_groups, picks)


def _read_entries(path):
    """读一个 sxhkd 配置文件，返回 (lines, None) 或 (None, OSError)。"""
    try:
        with open(path, encoding="utf-8") as fh:
            return fh.read().splitlines(), None
    except OSError as exc:
        return None, exc


# ---- --rows 模式：元数据协议 ----
# 元数据走环境变量 _KEYS_META，每行三列（kind<TAB>a<TAB>b）：
#   F 文件 标签   —— 要解析的 sxhkd 配置（插件片段的标签用插件名）
#   L 键位 描述   —— 框架自己的键位说明（优先于文件标签）
#   D 词 显示文本 —— 键位里各词的美化映射（如 super -> Super）


def parse_meta(raw):
    files, labels, display = [], {}, {}
    for lineno, line in enumerate(raw.splitlines(), 1):
        parts = line.split("\t")
        if len(parts) != 3:
            print(f"ui_keys: 元数据第 {lineno} 行格式错误", file=sys.stderr)
            continue
        kind, a, b = parts
        if kind == "F":
            files.append((a, b))
        elif kind == "L":
            labels[a] = b
        elif kind == "D":
            display[a] = b
        else:
            print(f"ui_keys: 元数据第 {lineno} 行类型未知: {kind}", file=sys.stderr)
    return files, labels, display


def prettify(key, display):
    return " ".join(display.get(word, word) for word in key.split())


def iter_key_rows(meta, show_all):
    files, labels, display = parse_meta(meta)
    seen = set()
    for path, file_label in files:
        lines, exc = _read_entries(path)
        if exc is not None:
            # 一个文件读不了不该拖垮整份列表：报到 stderr 继续下一个
            print(f"ui_keys: {exc}", file=sys.stderr)
            continue

        for key, cmds in iter_entries(lines):
            for expanded_key, expanded_cmd in expand(key, " ".join(cmds)):
                if not expanded_key or expanded_key in seen:
                    continue
                seen.add(expanded_key)
                label = labels.get(expanded_key) or file_label
                if not label and not show_all:
                    continue
                yield f"{prettify(expanded_key, display)}\t{label}\t{expanded_cmd}"


# ---- --align 模式：按显示宽度补齐 TSV 前两列（CJK 记 2 列） ----


def display_width(text):
    import unicodedata

    return sum(2 if unicodedata.east_asian_width(c) in ("W", "F") else 1 for c in text)


def align_fields(rows):
    if not rows:
        return []
    w0 = max(display_width(r[0]) for r in rows)
    wide = [r for r in rows if len(r) > 1]
    w1 = max(display_width(r[1]) for r in wide) if wide else 0

    out = []
    for r in rows:
        key = r[0]
        desc = r[1] if len(r) > 1 else ""
        tail = "\t".join(r[2:])
        line = (
            key + " " * (w0 - display_width(key)) + "  " + desc + " " * (w1 - display_width(desc))
        )
        out.append(f"{line}  {tail}" if tail else line)
    return out


def align_text(lines):
    rows = [line.rstrip("\n").split("\t") for line in lines if line.strip()]
    return "".join(f"{line}\n" for line in align_fields(rows))


def main():
    args = sys.argv[1:]
    if args[:1] == ["--rows"]:
        show_all = "--all" in args[1:]
        rows = list(iter_key_rows(os.environ.get("_KEYS_META", ""), show_all))
        if "--align" in args[1:]:
            # TUI 一次调用同时拿对齐后的显示行与隐藏的原始命令，避免再起一个 Python 对齐。
            # 协议仅 menu-keys.sh 消费：每行「显示行<US>原始命令」（US=\x1f，避开命令里的 TAB）；
            # 显示行里保留第三列供 fzf 展示，隐藏列供按行号回查原始命令，不参与显示。
            fields = [line.split("\t", 2) for line in rows]
            for aligned, row in zip(align_fields(fields), rows):
                cmd = row.split("\t", 2)[2]
                print(f"{aligned}\x1f{cmd}")
            return
        for line in rows:
            print(line)
        return
    if args[:1] == ["--align"]:
        sys.stdout.write(align_text(sys.stdin))
        return

    for path in args or ["sxhkdrc"]:
        lines, exc = _read_entries(path)
        if exc is not None:
            # 一个文件读不了不该拖垮整份列表：报到 stderr 继续下一个
            print(f"ui_keys: {exc}", file=sys.stderr)
            continue

        for key, cmds in iter_entries(lines):
            for expanded_key, expanded_cmd in expand(key, " ".join(cmds)):
                print(f"{path}\t{expanded_key}\t{expanded_cmd}")


if __name__ == "__main__":
    main()
