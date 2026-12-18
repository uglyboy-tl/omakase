#!/usr/bin/env python3
"""依赖一致性审计：比对组件 requires 声明与源码实际使用的命令/模块/库。

输入（stdin，TSV）：
  R <owner> <level> <spec> <label>
  M <owner> <source_path>
输出：<owner>\t<undeclared|unused>\t<cmd|py|lib>:<name>
"""

from __future__ import annotations

import ast
import pathlib
import re
import sys

KEYWORDS = set(
    "if then elif else fi for do done while until case esac in function select time coproc".split()
)
BUILTINS = (
    set(
        """
alias bg bind break builtin caller cd command compgen complete compopt continue declare dirs
disown echo enable eval exec exit export false fc fg getopts hash help history jobs kill let local
logout mapfile popd printf pushd pwd read readarray readonly return set shift shopt source suspend
test times trap true type typeset ulimit umask unalias unset wait . [ ]] ! { } [[
""".split()
    )
    | KEYWORDS
)


# 基础系统工具（coreutils / util-linux / procps / sed / awk 等）不列入组件依赖：
# 它们属于系统基线，缺了不是某个组件能单独降级的问题，逐个声明只会制造噪音。
BASE_COMMANDS = set(
    """
awk basename bash cat chmod cp cut date dirname expr find flock grep head hostname id ln ls
md5sum mkdir mkfifo mktemp mv paste pgrep pkill readlink realpath rm sed seq setsid sha256sum sh
sleep sort stat tail tee timeout touch tr uname uniq wc whoami xargs
""".split()
)
# X11 是桌面基础环境；libX11 缺了整个会话都起不来，不作为组件级依赖重复声明
BASE_LIBS = {"X11"}


def _add_functions(funcs: set[str], text: str) -> None:
    funcs.update(re.findall(r"^\s*(?:function\s+)?([A-Za-z_][A-Za-z0-9_.]*)\s*\(\)", text, re.M))


def collect_functions(root: pathlib.Path, extra_files: tuple[str, ...] = ()) -> set[str]:
    funcs: set[str] = set()
    for base in ("lib", "bin", "menu", "plugins", "themes", "tools"):
        top = root / base
        if not top.is_dir():
            continue
        for p in top.rglob("*"):
            if not p.is_file():
                continue
            if p.suffix == ".sh":
                pass
            elif p.suffix:
                continue
            else:
                try:
                    head = p.read_bytes()[:64]
                except OSError:
                    continue
                if not head.startswith(b"#!") or (b"bash" not in head and b"/sh" not in head):
                    continue
            try:
                text = p.read_text(errors="ignore")
            except OSError:
                continue
            _add_functions(funcs, text)
    # 用户插件（~/.config/omakase/plugins/…）不在仓库目录内，但同样要识别它自己的函数，
    # 否则会把 helper 调用误报成未声明的命令依赖
    for name in extra_files:
        try:
            text = pathlib.Path(name).read_text(errors="ignore")
        except OSError:
            continue
        _add_functions(funcs, text)
    return funcs


def _heredoc_markers(line: str) -> list[str]:
    markers: list[str] = []
    quote = None
    i = 0
    while i < len(line):
        c = line[i]
        if quote:
            if c == "\\" and quote == '"':
                i += 2
                continue
            if c == quote:
                quote = None
            i += 1
            continue
        if c in "'\"":
            quote = c
            i += 1
            continue
        if c == "#" and (i == 0 or line[i - 1] in " \t"):
            break
        if line.startswith("<<", i) and not line.startswith("<<<", i):
            j = i + 2
            if j < len(line) and line[j] == "-":
                j += 1
            while j < len(line) and line[j] in " \t":
                j += 1
            m = re.match(r"['\"]?([A-Za-z_][A-Za-z0-9_]*)", line[j:])
            if m:
                markers.append(m.group(1))
        i += 1
    return markers


def strip_heredocs(text: str) -> str:
    lines = text.splitlines()
    out: list[str] = []
    marker = None
    pending: list[str] = []
    for line in lines:
        if marker is not None:
            if line.strip() == marker:
                marker = pending.pop(0) if pending else None
            out.append("")
            continue
        markers = _heredoc_markers(line)
        if markers:
            marker = markers[0]
            pending.extend(markers[1:])
        out.append(line)
    return "\n".join(out)


def tokenize(text: str) -> list[str]:
    text = strip_heredocs(text)
    toks: list[str] = []
    buf = ""
    i = 0
    n = len(text)
    quote = None
    paren_stack: list[str | None] = []

    def flush() -> None:
        nonlocal buf
        if buf:
            toks.append(buf)
            buf = ""

    while i < n:
        c = text[i]
        if quote:
            if c == "\\" and quote == '"' and i + 1 < n:
                buf += text[i + 1]
                i += 2
                continue
            if quote == '"' and text.startswith("$((", i):
                j = i + 3
                depth = 2
                while j < n and depth > 0:
                    if text[j] == "(":
                        depth += 1
                    elif text[j] == ")":
                        depth -= 1
                    j += 1
                buf += "0"
                i = j
                continue
            if quote == '"' and text.startswith("$(", i):
                flush()
                toks.append("$(")
                paren_stack.append('"')
                quote = None
                i += 2
                continue
            if c == quote:
                quote = None
                i += 1
                continue
            if c == "\n":
                buf += " "
                i += 1
                continue
            buf += c
            i += 1
            continue
        if text.startswith("$((", i):
            j = i + 3
            depth = 2
            while j < n and depth > 0:
                if text[j] == "(":
                    depth += 1
                elif text[j] == ")":
                    depth -= 1
                j += 1
            flush()
            toks.append("0")
            i = j
            continue
        if c == "(" and i + 1 < n and text[i + 1] == "(":
            j = i + 2
            depth = 2
            while j < n and depth > 0:
                if text[j] == "(":
                    depth += 1
                elif text[j] == ")":
                    depth -= 1
                j += 1
            flush()
            toks.append("0")
            i = j
            continue
        if c == "{" and i + 1 < n and re.match(r"[A-Za-z_]", text[i + 1]):
            m = re.match(r"\{[A-Za-z_][A-Za-z0-9_]*\}", text[i:])
            if m:
                flush()
                toks.append(m.group(0))
                i += len(m.group(0))
                continue
        if c in "'\"":
            quote = c
            i += 1
            continue
        if c == "\\" and i + 1 < n and text[i + 1] == "\n":
            i += 2
            continue
        if c == "#" and (i == 0 or text[i - 1] in " \t\n;|&()<>"):
            while i < n and text[i] != "\n":
                i += 1
            continue
        if c in " \t":
            flush()
            i += 1
            continue
        if c == "\n":
            flush()
            toks.append(";")
            i += 1
            continue
        if text.startswith("&&", i) or text.startswith("||", i) or text.startswith(";;", i):
            flush()
            toks.append(text[i : i + 2])
            i += 2
            continue
        if c == "$" and i + 1 < n and text[i + 1] == "(":
            flush()
            toks.append("$(")
            paren_stack.append(None)
            i += 2
            continue
        if c in ";|&(){}<>":
            if c in "<>" and i + 1 < n and text[i + 1] in ">&":
                flush()
                toks.append(text[i : i + 2])
                i += 2
                continue
            if c == "(":
                paren_stack.append(None)
            elif c == ")" and paren_stack:
                saved = paren_stack.pop()
                if saved is not None:
                    quote = saved
            flush()
            toks.append(c)
            i += 1
            continue
        if c == "`":
            flush()
            toks.append("`")
            i += 1
            continue
        buf += c
        i += 1
    flush()
    return toks


def shell_commands(text: str) -> list[str]:
    toks = tokenize(text)
    out: list[str] = []
    idx = 0
    state = "cmd"
    expect = True
    redir = False
    skip_fn = False
    skip_do = False
    case_depth = 0
    while idx < len(toks):
        t = toks[idx]
        idx += 1
        if redir:
            redir = False
            continue
        if t in (">", ">>", "<", "<<", "<<<", ">&", "<&"):
            redir = True
            continue
        if skip_do:
            if t == "do":
                skip_do = False
                state = "cmd"
                expect = True
            continue
        if skip_fn:
            skip_fn = False
            continue
        if state == "case_word":
            if t == "in":
                state = "case_pat"
            continue
        if state == "case_pat":
            if t == "esac":
                state = "cmd"
                case_depth = max(0, case_depth - 1)
                expect = False
                continue
            if t == ";":
                continue
            if t == ")":
                state = "cmd"
                expect = True
                continue
            continue
        if t == ";;":
            if case_depth > 0:
                state = "case_pat"
            expect = False
            continue
        if t == "esac":
            if case_depth > 0:
                case_depth -= 1
            state = "cmd"
            expect = False
            continue
        if t == "case":
            case_depth += 1
            state = "case_word"
            expect = False
            continue
        if t in ("for", "select"):
            skip_do = True
            expect = False
            continue
        if t == "function":
            skip_fn = True
            expect = False
            continue
        if t == "[[":
            while idx < len(toks) and toks[idx] != "]]":
                idx += 1
            if idx < len(toks):
                idx += 1
            expect = False
            continue
        if t == "[":
            while idx < len(toks) and toks[idx] != "]":
                idx += 1
            if idx < len(toks):
                idx += 1
            expect = False
            continue
        if t in ("if", "then", "elif", "else", "while", "until", "do", "!", "time", "coproc"):
            expect = True
            continue
        if t in ("fi", "done"):
            expect = False
            continue
        if t in (";", "&&", "||", "|", "&", "(", ")", "{", "}", "$(", "`"):
            expect = True
            continue
        if re.match(r"^[A-Za-z_][A-Za-z0-9_]*\+?=$", t) and idx < len(toks) and toks[idx] == "(":
            depth = 0
            while idx < len(toks):
                u = toks[idx]
                idx += 1
                if u == "(":
                    depth += 1
                elif u == ")":
                    depth -= 1
                    if depth == 0:
                        break
            expect = False
            continue
        if t == "command":
            if idx < len(toks) and toks[idx] in ("-v", "-V"):
                idx += 1
                if idx < len(toks):
                    arg = toks[idx]
                    idx += 1
                    if re.match(r"^[A-Za-z_][A-Za-z0-9_.+-]*$", arg):
                        out.append(arg)
            elif idx < len(toks) and not toks[idx].startswith("-"):
                arg = toks[idx]
                idx += 1
                if re.match(r"^[A-Za-z_][A-Za-z0-9_.+-]*$", arg):
                    out.append(arg)
            expect = False
            continue
        if t == "type" and idx < len(toks) and toks[idx] in ("-P", "-p", "-t", "-f"):
            idx += 1
            if idx < len(toks):
                arg = toks[idx]
                idx += 1
                if re.match(r"^[A-Za-z_][A-Za-z0-9_.+-]*$", arg):
                    out.append(arg)
            expect = False
            continue
        if not expect:
            continue
        if t in BUILTINS:
            expect = False
            continue
        if re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", t):
            continue
        if not re.match(r"^[A-Za-z_][A-Za-z0-9_.+-]*$", t):
            expect = False
            continue
        if idx < len(toks) and toks[idx] == "(":
            expect = False
            continue
        out.append(t)
        expect = False
    return out


def python_usage(text: str) -> tuple[set[str], set[str], set[str]]:
    cmds: set[str] = set()
    mods: set[str] = set()
    libs: set[str] = set()
    try:
        tree = ast.parse(text)
    except SyntaxError:
        return cmds, mods, libs
    std = set(getattr(sys, "stdlib_module_names", ()))
    for node in ast.walk(tree):
        if isinstance(node, ast.Import):
            for a in node.names:
                name = a.name.split(".")[0]
                if name not in std:
                    mods.add(name)
        elif isinstance(node, ast.ImportFrom):
            if node.level == 0 and node.module:
                name = node.module.split(".")[0]
                if name not in std:
                    mods.add(name)
        elif isinstance(node, ast.Call):
            f = node.func
            if isinstance(f, ast.Attribute) and f.attr == "which" and node.args:
                a = node.args[0]
                if isinstance(a, ast.Constant) and isinstance(a.value, str):
                    cmds.add(a.value)
            if isinstance(f, ast.Attribute) and f.attr in (
                "run",
                "Popen",
                "check_output",
                "check_call",
                "call",
            ):
                a = node.args[0] if node.args else None
                if isinstance(a, (ast.List, ast.Tuple)) and a.elts:
                    e = a.elts[0]
                    if isinstance(e, ast.Constant) and isinstance(e.value, str):
                        cmds.add(e.value)
                if isinstance(a, ast.Constant) and isinstance(a.value, str):
                    cmds.add(a.value.split()[0])
            if isinstance(f, ast.Attribute) and f.attr in ("CDLL", "LoadLibrary", "find_library"):
                a = node.args[0] if node.args else None
                if isinstance(a, ast.Constant) and isinstance(a.value, str):
                    if f.attr == "find_library":
                        libs.add(a.value)
                    else:
                        m = re.search(r"lib([A-Za-z0-9_]+)\.so(?:\.\d+)?", a.value)
                        if m:
                            libs.add(m.group(1))
    return cmds, mods, libs


def normalize_lib(name: str) -> str:
    return name.split(".so")[0]


def parse_input(text: str):
    rows: list[tuple[str, str, str, str]] = []
    owner_unit: dict[str, str] = {}
    sources: dict[str, list[str]] = {}
    for line in text.splitlines():
        parts = line.split("\t")
        if not parts:
            continue
        if parts[0] == "R" and len(parts) >= 5:
            rows.append((parts[1], parts[2], parts[3], parts[4]))
        elif parts[0] == "M" and len(parts) >= 4:
            owner, unit, source = parts[1], parts[2], parts[3]
            owner_unit[owner] = unit
            unit_sources = sources.setdefault(unit, [])
            if source not in unit_sources:
                unit_sources.append(source)
    return rows, owner_unit, sources


def scan_source(path: str, funcs: set[str]) -> tuple[set[str], set[str], set[str]]:
    p = pathlib.Path(path)
    try:
        text = p.read_text(errors="ignore")
    except OSError:
        return set(), set(), set()
    if p.suffix == ".py":
        cmds, mods, libs = python_usage(text)
        cmds.discard("omakase")
        return cmds, mods, libs
    cmds: set[str] = set()
    for c in shell_commands(text):
        if (
            c in BUILTINS
            or c in funcs
            or c in ("omakase", "sh")
            or len(c) <= 1
            or "." in c
            or ":" in c
            or c.startswith("$")
            or c.startswith("-")
            or re.match(r"^[A-Z_]+$", c)
        ):
            continue
        cmds.add(c)
    return cmds, set(), set()


def text_has_word(text: str, word: str) -> bool:
    return re.search(rf"(?<![A-Za-z0-9_.\-]){re.escape(word)}(?![A-Za-z0-9_.\-])", text) is not None


def main(argv: list[str]) -> int:
    if len(argv) < 2:
        print("usage: deps_audit.py <repo_root>", file=sys.stderr)
        return 2
    root = pathlib.Path(argv[1])
    rows, owner_unit, sources = parse_input(sys.stdin.read())
    root_resolved = root.resolve()
    extra_files = tuple(
        dict.fromkeys(
            src
            for paths in sources.values()
            for src in paths
            if not pathlib.Path(src).resolve().is_relative_to(root_resolved)
        )
    )
    funcs = collect_functions(root, extra_files)

    baseline_cmds: set[str] = set(BASE_COMMANDS)
    baseline_libs: set[str] = set(BASE_LIBS)
    declared: dict[str, dict[str, set[str]]] = {}
    for owner, _level, spec, _label in rows:
        unit = owner_unit.get(owner)
        if unit is None:
            if owner in ("core", "render"):
                kind, _, body = spec.partition(":")
                if kind == "cmd":
                    baseline_cmds.update(a for a in body.split("|") if a)
            continue
        entry = declared.setdefault(unit, {"cmd": set(), "py": set(), "lib": set()})
        kind, _, body = spec.partition(":")
        if kind == "cmd":
            entry["cmd"].update(a for a in body.split("|") if a)
        elif kind == "py" and body:
            entry["py"].add(body)
        elif kind == "lib" and body:
            entry["lib"].add(normalize_lib(body))

    for unit in sorted(sources):
        entry = declared.get(unit, {"cmd": set(), "py": set(), "lib": set()})
        used_cmd: set[str] = set()
        used_py: set[str] = set()
        used_lib: set[str] = set()
        texts: list[str] = []
        for src in sources[unit]:
            try:
                texts.append(pathlib.Path(src).read_text(errors="ignore"))
            except OSError:
                continue
            c, p, libname = scan_source(src, funcs)
            used_cmd |= c
            used_py |= p
            used_lib |= libname
        text = "\n".join(texts)
        for c in sorted(used_cmd - entry["cmd"] - baseline_cmds):
            print(f"{unit}\tundeclared\tcmd:{c}")
        for m in sorted(used_py - entry["py"]):
            print(f"{unit}\tundeclared\tpy:{m}")
        for libname in sorted(used_lib - entry["lib"] - baseline_libs):
            print(f"{unit}\tundeclared\tlib:{libname}")
        dynamic = any(
            k in text
            for k in (
                "requires_check",
                "requires_check_self",
                "requires_rows",
            )
        )
        if not dynamic:
            for c in sorted(entry["cmd"]):
                if not text_has_word(text, c):
                    print(f"{unit}\tunused\tcmd:{c}")
        for m in sorted(entry["py"] - used_py):
            print(f"{unit}\tunused\tpy:{m}")
        for libname in sorted(entry["lib"] - used_lib):
            print(f"{unit}\tunused\tlib:{libname}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
