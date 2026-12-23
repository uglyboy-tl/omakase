#!/usr/bin/env bash
# doctor/report.sh - 统一诊断记录与渲染（唯一输出点）
#
# 诊断项固定为 level/item/message/hint 四个字段；人类可读与 JSON 从同一份记录渲染。
# 直接调用某个检查函数（单测）时未 begin，退回即时人读输出。

_DOCTOR_COLLECT=0
_DOCTOR_FORMAT=human
_DOCTOR_VERBOSE=0
_DOCTOR_FILE=""
_DOCTOR_SECTION_KEY=""
_DOCTOR_SECTION_LABEL=""
_DOCTOR_OK=0
_DOCTOR_NOTE=0
_DOCTOR_BAD=0
_DOCTOR_HAS_OUTPUT=0

_shrink_path() { printf '%s' "${1/#$HOME/~}"; }

_doctor_clean() {
  local s="$1"
  s="${s//$'\t'/ }"
  s="${s//$'\n'/ }"
  printf '%s' "$s"
}

doctor_report_begin() { # <human|json> [verbose]
  _DOCTOR_COLLECT=1
  _DOCTOR_FORMAT="$1"
  _DOCTOR_VERBOSE="${2:-0}"
  _DOCTOR_FILE="$(mktemp)"
  _DOCTOR_SECTION_KEY=""
  _DOCTOR_SECTION_LABEL=""
  _DOCTOR_OK=0
  _DOCTOR_NOTE=0
  _DOCTOR_BAD=0
  _DOCTOR_HAS_OUTPUT=0
}

doctor_report_finish() {
  if [ "$_DOCTOR_FORMAT" = json ]; then
    _doctor_emit_json
  else
    _doctor_render_human
  fi
  rm -f "$_DOCTOR_FILE"
  _DOCTOR_COLLECT=0
  _DOCTOR_FILE=""
}

doctor_report_title() { # <标题>
  if [ "$_DOCTOR_COLLECT" = 1 ]; then
    printf 'T\t%s\n' "$(_doctor_clean "$1")" >> "$_DOCTOR_FILE"
  else
    printf '%s\n' "$1"
    _DOCTOR_HAS_OUTPUT=1
  fi
}

doctor_report_section() { # <key> <标题>
  local key="$1" label="$2"
  [ "$_DOCTOR_SECTION_KEY" = "$key" ] && return 0
  _DOCTOR_SECTION_KEY="$key"
  _DOCTOR_SECTION_LABEL="$label"
  if [ "$_DOCTOR_COLLECT" = 1 ]; then
    printf 'S\t%s\t%s\n' "$key" "$(_doctor_clean "$label")" >> "$_DOCTOR_FILE"
    return 0
  fi
  [ "$_DOCTOR_HAS_OUTPUT" = 0 ] || printf '\n'
  printf '%s\n' "$label"
  _DOCTOR_HAS_OUTPUT=1
}

doctor_finding() { # <ok|note|bad> <item> <message> [hint]
  local level="$1" item msg hint
  item="$(_doctor_clean "${2:--}")"
  msg="$(_doctor_clean "$3")"
  hint="$(_doctor_clean "${4:-}")"
  case "$level" in
    ok) _DOCTOR_OK=$((_DOCTOR_OK + 1)) ;;
    note) _DOCTOR_NOTE=$((_DOCTOR_NOTE + 1)) ;;
    bad) _DOCTOR_BAD=$((_DOCTOR_BAD + 1)) ;;
    *) return 1 ;;
  esac
  if [ "$_DOCTOR_COLLECT" = 1 ]; then
    printf 'F\t%s\t%s\t%s\t%s\t%s\n' "$_DOCTOR_SECTION_KEY" "$level" "$item" "$msg" "$hint" >> "$_DOCTOR_FILE"
    return 0
  fi
  _DOCTOR_HAS_OUTPUT=1
  case "$level" in
    ok) printf '  ✓ %s\n' "$msg" ;;
    note) printf '  - %s\n' "$msg" ;;
    bad) printf '  ✗ %s\n' "$msg" ;;
  esac
  [ -z "$hint" ] || printf '      → 修复：%s\n' "$hint"
}

doctor_ok() { doctor_finding ok "$1" "$2" ""; }
doctor_note() { doctor_finding note "$1" "$2" "${3:-}"; }
doctor_bad() { doctor_finding bad "$1" "$2" "${3:-}"; }

_doctor_render_human() {
  local kind key level item msg hint section_open=0 show
  while IFS=$'\t' read -r kind key level item msg hint; do
    case "$kind" in
      T) printf '%s\n' "$key" ;;
      S)
        _DOCTOR_SECTION_LABEL="$level"
        section_open=0
        ;;
      F)
        show=0
        case "$level" in
          bad | note) show=1 ;;
          ok) [ "$_DOCTOR_VERBOSE" = 1 ] && show=1 ;;
        esac
        [ "$show" = 1 ] || continue
        if [ "$section_open" = 0 ]; then
          printf '\n%s\n' "$_DOCTOR_SECTION_LABEL"
          section_open=1
        fi
        case "$level" in
          ok) printf '  ✓ %s\n' "$msg" ;;
          note) printf '  - %s\n' "$msg" ;;
          bad) printf '  ✗ %s\n' "$msg" ;;
        esac
        [ -z "$hint" ] || printf '      → 修复：%s\n' "$hint"
        ;;
    esac
  done < "$_DOCTOR_FILE"
  printf '\n体检：✓ %s 项通过，✗ %s 项异常，- %s 条提示\n' "$_DOCTOR_OK" "$_DOCTOR_BAD" "$_DOCTOR_NOTE"
}

_doctor_emit_json() {
  python3 - "$_DOCTOR_FILE" << 'PY'
import json
import sys

title = ""
version = ""
sections = []
by_key = {}
counts = {"ok": 0, "note": 0, "bad": 0}
for raw in open(sys.argv[1], encoding="utf-8"):
    parts = raw.rstrip("\n").split("\t", 5)
    if not parts:
        continue
    kind = parts[0]
    if kind == "T":
        title = parts[1] if len(parts) > 1 else ""
        version = title.split(" ", 1)[1] if " " in title else title
    elif kind == "S" and len(parts) >= 3:
        section = {"key": parts[1], "name": parts[2], "items": []}
        sections.append(section)
        by_key[parts[1]] = section
    elif kind == "F" and len(parts) >= 5:
        key, level, item, message = parts[1], parts[2], parts[3], parts[4]
        hint = parts[5] if len(parts) > 5 else ""
        if key not in by_key:
            continue
        row = {"level": level, "item": item, "message": message}
        if hint:
            row["hint"] = hint
        by_key[key]["items"].append(row)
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
