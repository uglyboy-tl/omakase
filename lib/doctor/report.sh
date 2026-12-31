#!/usr/bin/env bash
# doctor/report.sh - 统一诊断记录与渲染（唯一输出点）
#
# 体检记录问题项（error/warn），探查记录因果链步骤；人读与 JSON 同源。
# 直接调用记录函数（单测）时未 begin，退回即时人读输出。

_DOCTOR_COLLECT=0
_DOCTOR_FORMAT=human
_DOCTOR_MODE=check
_DOCTOR_TARGET=""
_DOCTOR_FILE=""
_DOCTOR_VERSION=""
_DOCTOR_ERROR=0
_DOCTOR_WARN=0

_shrink_path() { printf '%s' "${1/#$HOME/~}"; }

_doctor_clean() {
  local s="$1"
  s="${s//$'\t'/ }"
  s="${s//$'\n'/ }"
  printf '%s' "$s"
}

_doctor_line() { # <缩进> <ok|warn|error> <消息> [提示]
  local indent="$1" level="$2" msg="$3" hint="${4:-}" mark
  case "$level" in
    ok) mark='✓' ;;
    warn) mark='-' ;;
    error) mark='✗' ;;
    *) return 1 ;;
  esac
  printf '%s%s %s\n' "$indent" "$mark" "$msg"
  [ -z "$hint" ] || printf '%s    → %s\n' "$indent" "$hint"
}

doctor_report_begin() { # <human|json> <check|explain> [target]
  _DOCTOR_COLLECT=1
  _DOCTOR_FORMAT="$1"
  _DOCTOR_MODE="$2"
  _DOCTOR_TARGET="${3:-}"
  _DOCTOR_FILE="$(mktemp)"
  _DOCTOR_VERSION=""
  _DOCTOR_ERROR=0
  _DOCTOR_WARN=0
}

doctor_report_title() { # <版本>
  _DOCTOR_VERSION="$1"
  if [ "$_DOCTOR_COLLECT" = 1 ]; then
    printf 'T\t%s\n' "$(_doctor_clean "$1")" >> "$_DOCTOR_FILE"
  fi
}

doctor_report_item() { # <error|warn> <id> <domain> <target> <message> [hint]
  local level="$1" id msg hint target
  id="$(_doctor_clean "${2:--}")"
  target="$(_doctor_clean "${4:--}")"
  msg="$(_doctor_clean "${5:-}")"
  hint="$(_doctor_clean "${6:-}")"
  case "$level" in
    error) _DOCTOR_ERROR=$((_DOCTOR_ERROR + 1)) ;;
    warn) _DOCTOR_WARN=$((_DOCTOR_WARN + 1)) ;;
    *) return 1 ;;
  esac
  if [ "$_DOCTOR_COLLECT" = 1 ]; then
    printf 'F\t%s\t%s\t%s\t%s\t%s\t%s\n' "$level" "$id" "$(_doctor_clean "${3:-}")" "$target" "$msg" "$hint" >> "$_DOCTOR_FILE"
    return 0
  fi
  _doctor_line "" "$level" "$msg" "$hint"
}

doctor_error() { doctor_report_item error "$@"; }
doctor_warn() { doctor_report_item warn "$@"; }

doctor_step() { # <ok|warn|error> <message> [hint]
  local level="$1" msg hint
  msg="$(_doctor_clean "$2")"
  hint="$(_doctor_clean "${3:-}")"
  case "$level" in
    error) _DOCTOR_ERROR=$((_DOCTOR_ERROR + 1)) ;;
    warn) _DOCTOR_WARN=$((_DOCTOR_WARN + 1)) ;;
    ok) ;;
    *) return 1 ;;
  esac
  if [ "$_DOCTOR_COLLECT" = 1 ]; then
    printf 'P\t%s\t%s\t%s\n' "$level" "$msg" "$hint" >> "$_DOCTOR_FILE"
    return 0
  fi
  _doctor_line "  " "$level" "$msg" "$hint"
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

_doctor_render_human() {
  local kind level _item_id _domain _target msg hint
  if [ "$_DOCTOR_MODE" = explain ]; then
    while IFS=$'\t' read -r kind level msg hint; do
      [ "$kind" = P ] && _doctor_line "  " "$level" "$msg" "$hint"
    done < "$_DOCTOR_FILE"
    return 0
  fi

  local any=0
  while IFS=$'\t' read -r kind level _item_id _domain _target msg hint; do
    if [ "$kind" = F ]; then
      any=1
      _doctor_line "" "$level" "$msg" "$hint"
    fi
  done < "$_DOCTOR_FILE"
  if [ "$any" = 0 ]; then
    printf '体检：未发现问题\n'
  else
    printf '\n体检：%s 项异常，%s 条提示\n' "$_DOCTOR_ERROR" "$_DOCTOR_WARN"
  fi
}

_doctor_emit_json() {
  python3 - "$_DOCTOR_FILE" "$_DOCTOR_MODE" "$_DOCTOR_TARGET" "$_DOCTOR_VERSION" << 'PY'
import json
import sys

path, mode, target, version = sys.argv[1:5]
items = []
steps = []
for raw in open(path, encoding="utf-8"):
    parts = raw.rstrip("\n").split("\t")
    if not parts:
        continue
    if parts[0] == "F" and len(parts) >= 7:
        _, level, item_id, domain, item_target, message, hint = parts[:7]
        row = {"id": item_id, "level": level, "domain": domain, "target": item_target, "message": message}
        if hint:
            row["hint"] = hint
        items.append(row)
    elif parts[0] == "P" and len(parts) >= 3:
        row = {"level": parts[1], "message": parts[2]}
        if len(parts) > 3 and parts[3]:
            row["hint"] = parts[3]
        steps.append(row)
if mode == "explain":
    payload = {
        "title": f"omakase {version}",
        "version": version,
        "mode": "explain",
        "target": target,
        "ok": not any(s["level"] == "error" for s in steps),
        "steps": steps,
    }
else:
    counts = {
        "error": sum(1 for i in items if i["level"] == "error"),
        "warn": sum(1 for i in items if i["level"] == "warn"),
    }
    payload = {
        "title": f"omakase {version}",
        "version": version,
        "mode": "check",
        "ok": counts["error"] == 0,
        "counts": counts,
        "items": items,
    }
print(json.dumps(payload, ensure_ascii=False, indent=2))
PY
}
