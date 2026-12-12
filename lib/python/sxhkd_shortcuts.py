#!/usr/bin/env python3
# 解析 sxhkdrc，输出花括号展开后的 "键位<TAB>命令"（键位与命令的组按索引对齐）。
import itertools
import re
import sys

_RANGE_INT = re.compile(r"(\d+)-(\d+)")
_RANGE_CHR = re.compile(r"(.)-(.)")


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
    m = _RANGE_INT.fullmatch(part)
    if m:
        return [str(x) for x in range(int(m[1]), int(m[2]) + 1)]
    m = _RANGE_CHR.fullmatch(part)
    if m:
        return [chr(x) for x in range(ord(m[1]), ord(m[2]) + 1)]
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


def main():
    for path in sys.argv[1:] or ["sxhkdrc"]:
        try:
            with open(path, encoding="utf-8") as fh:
                lines = fh.read().splitlines()
        except OSError as exc:
            # 一个文件读不了不该拖垮整份列表：报到 stderr 继续下一个
            print(f"sxhkd_shortcuts: {exc}", file=sys.stderr)
            continue

        for key, cmds in iter_entries(lines):
            for expanded_key, expanded_cmd in expand(key, " ".join(cmds)):
                print(f"{path}\t{expanded_key}\t{expanded_cmd}")


if __name__ == "__main__":
    main()
