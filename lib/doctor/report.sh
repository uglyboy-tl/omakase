#!/usr/bin/env bash
# doctor/report.sh - 体检结果记录与渲染
#
# 检查段只调用 _ok / _bad / _note / _detail 记下「状态 + 一句话 + 修复方案」，不直接拼终端输出；
# 人类可读文本与 --json 都在这里从同一份记录渲染，退出码只看 _REPORT_BAD。
# 默认人读输出只展示诊断（bad/fix）与提示（note），--verbose 才展开 ok/info 明细；
# 直接调用某个 doctor_* 段（单测）时未 report_begin，_report_* 退回即时输出。

_REPORT_COLLECT=0
_REPORT_FILE=""
_REPORT_OK=0
_REPORT_BAD=0
_REPORT_NOTE=0
_REPORT_HAS_OUTPUT=0
_REPORT_VERBOSE=0

_shrink_path() { printf '%s' "${1/#$HOME/~}"; }

_report_mark() {
  case "$1" in
    ok) printf '✓' ;;
    bad) printf '✗' ;;
    *) printf '-' ;;
  esac
}

_report_item() { # <ok|bad|note|info|fix> <消息>
  local level="$1" msg="$2"
  msg="${msg//$'\t'/ }"
  msg="${msg//$'\n'/ }"
  case "$level" in
    ok) _REPORT_OK=$((_REPORT_OK + 1)) ;;
    bad) _REPORT_BAD=$((_REPORT_BAD + 1)) ;;
    note) _REPORT_NOTE=$((_REPORT_NOTE + 1)) ;;
  esac
  if [ "$_REPORT_COLLECT" = 1 ]; then
    printf 'I\t%s\t%s\n' "$level" "$msg" >> "$_REPORT_FILE"
    return 0
  fi
  _REPORT_HAS_OUTPUT=1
  case "$level" in
    ok | bad | note) printf '  %s %s\n' "$(_report_mark "$level")" "$msg" ;;
    fix) printf '      → 修复：%s\n' "$msg" ;;
    info) printf '%s\n' "$msg" ;;
  esac
}

_ok() { _report_item ok "$*"; }
_bad() { # <消息> [修复方案]
  _report_item bad "$1"
  [ -z "${2:-}" ] || _report_item fix "$2"
}
_fix() { _report_item fix "$*"; }
_note() { _report_item note "$*"; }
_detail() { _report_item info "$*"; }

_report_title() { # <标题>
  if [ "$_REPORT_COLLECT" = 1 ]; then
    printf 'T\t%s\n' "$1" >> "$_REPORT_FILE"
  else
    printf '%s\n' "$1"
    _REPORT_HAS_OUTPUT=1
  fi
}

_report_section() { # <分节标题>
  if [ "$_REPORT_COLLECT" = 1 ]; then
    printf 'S\t%s\n' "$1" >> "$_REPORT_FILE"
  else
    [ "$_REPORT_HAS_OUTPUT" = 0 ] || printf '\n'
    printf '%s\n' "$1"
    _REPORT_HAS_OUTPUT=1
  fi
}

_report_begin() { # <human|json> [verbose]
  _REPORT_COLLECT=1
  _REPORT_FORMAT="$1"
  _REPORT_VERBOSE="${2:-0}"
  _REPORT_FILE="$(mktemp)"
  _REPORT_OK=0
  _REPORT_BAD=0
  _REPORT_NOTE=0
  _REPORT_HAS_OUTPUT=0
}

_report_finish() {
  if [ "$_REPORT_FORMAT" = json ]; then
    _report_emit_json
  else
    _report_render_human
  fi
  rm -f "$_REPORT_FILE"
  _REPORT_COLLECT=0
  _REPORT_FILE=""
}

_report_render_human() {
  local kind a b section="" section_open=0 show
  while IFS=$'\t' read -r kind a b; do
    case "$kind" in
      T) printf '%s\n' "$a" ;;
      S)
        section="$a"
        section_open=0
        ;;
      I)
        show=0
        case "$a" in
          bad | note | fix) show=1 ;;
          ok | info)
            if [ "$_REPORT_VERBOSE" = 1 ]; then
              show=1
            fi
            ;;
        esac
        [ "$show" = 1 ] || continue
        if [ "$section_open" = 0 ]; then
          printf '\n%s\n' "$section"
          section_open=1
        fi
        case "$a" in
          ok | bad | note) printf '  %s %s\n' "$(_report_mark "$a")" "$b" ;;
          fix) printf '      → 修复：%s\n' "$b" ;;
          info) printf '%s\n' "$b" ;;
        esac
        ;;
    esac
  done < "$_REPORT_FILE"
  printf '\n体检：✓ %s 项通过，✗ %s 项异常，- %s 条提示\n' "$_REPORT_OK" "$_REPORT_BAD" "$_REPORT_NOTE"
}

_report_emit_json() {
  python3 - "$_REPORT_FILE" << 'PY'
import json
import sys

title = ""
version = ""
sections = []
for raw in open(sys.argv[1], encoding="utf-8"):
    parts = raw.rstrip("\n").split("\t", 2)
    if not parts:
        continue
    kind = parts[0]
    if kind == "T":
        title = parts[1] if len(parts) > 1 else ""
        version = title.split(" ", 1)[1] if " " in title else title
    elif kind == "S":
        sections.append({"name": parts[1] if len(parts) > 1 else "", "items": []})
    elif kind == "I" and len(parts) == 3 and sections:
        level, message = parts[1], parts[2]
        if level == "fix":
            if sections[-1]["items"]:
                sections[-1]["items"][-1]["fix"] = message
        else:
            sections[-1]["items"].append({"level": level, "message": message})

counts = {"ok": 0, "bad": 0, "note": 0}
for section in sections:
    for item in section["items"]:
        level = item["level"]
        if level in counts:
            counts[level] += 1
print(
    json.dumps(
        {
            "title": title,
            "version": version,
            "ok": counts["bad"] == 0,
            "counts": counts,
            "sections": sections,
        },
        ensure_ascii=False,
        indent=2,
    )
)
PY
}
