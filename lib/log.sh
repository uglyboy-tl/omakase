#!/usr/bin/env bash
# log.sh - 落文件的日志（systemd user journal 收不到 unit 的 stdout/stderr）

[[ -n "${_LOG_LOADED:-}" ]] && return 0
_LOG_LOADED=1

: "${XDG_STATE_HOME:=$HOME/.local/state}"
OMAKASE_LOG_DIR="${OMAKASE_LOG_DIR:-$XDG_STATE_HOME/omakase/logs}"

omakase_log_path() { printf '%s/%s.log\n' "$OMAKASE_LOG_DIR" "$1"; }

# 日志无外部轮转：超过上限就只留尾部，避免常驻进程把状态目录写成无底洞
omakase_log_trim() { # <路径> [上限字节] [保留字节]
  local path="$1" max="${2:-262144}" keep="${3:-131072}" size
  [ -f "$path" ] || return 0
  size="$(stat -c %s "$path" 2>/dev/null || printf 0)"
  [ "$size" -gt "$max" ] || return 0
  # 从字节位置切会切开一个多字节字符，丢掉被切开的首行
  local tmp="$path.trim"
  tail -c "$keep" "$path" 2>/dev/null | tail -n +2 > "$tmp" || { rm -f "$tmp"; return 0; }
  # 尾部没有换行时上面会得到空文件（丢掉被切开的首行等于丢掉全部），退回硬截
  [ -s "$tmp" ] || tail -c "$keep" "$path" > "$tmp" 2>/dev/null
  # 原地覆盖而不是 mv：换 inode 会让持有旧 FD 的进程写进已删除文件
  cat "$tmp" > "$path" 2>/dev/null
  rm -f "$tmp"
}

omakase_log() { # <名字> <消息...>
  local name="$1"
  shift
  local path
  path="$(omakase_log_path "$name")"
  mkdir -p "$OMAKASE_LOG_DIR" 2>/dev/null || true
  omakase_log_trim "$path"
  printf '%s %s\n' "$(date '+%F %T')" "$*" >> "$path" 2>/dev/null || true
}
