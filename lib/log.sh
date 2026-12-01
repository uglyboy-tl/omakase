#!/usr/bin/env bash
# log.sh - 落文件的日志（systemd user journal 收不到 unit 的 stdout/stderr）

[[ -n "${_LOG_LOADED:-}" ]] && return 0
_LOG_LOADED=1

: "${XDG_STATE_HOME:=$HOME/.local/state}"
OMAKASE_LOG_DIR="${OMAKASE_LOG_DIR:-$XDG_STATE_HOME/omakase/logs}"

omakase_log_path() { printf '%s/%s.log\n' "$OMAKASE_LOG_DIR" "$1"; }

omakase_log() { # <名字> <消息...>
  local name="$1"
  shift
  local path
  path="$(omakase_log_path "$name")"
  mkdir -p "$OMAKASE_LOG_DIR" 2>/dev/null || true
  printf '%s %s\n' "$(date '+%F %T')" "$*" >> "$path" 2>/dev/null || true
}
