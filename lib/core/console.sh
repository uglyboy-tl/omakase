#!/usr/bin/env bash
# core/console.sh - 输出底座：写一行 + 非交互时的重定向保护
#
# 取自 bashlet 的 lib/std/console.sh 与 lib/std/console.epipe.sh（MIT），
# 只留本项目用到的部分（宽度对齐那套没需求，见 docs/architecture.md）。

# 唯一的写入口：<目标> <文本...>，目标是 "-" 走 stdout，其余当作文件追加
console.line() {
  if [ "$1" = "-" ]; then
    printf '%s\n' "${*:2}"
  else
    printf '%s\n' "${*:2}" >> "$1"
  fi
}

console.stdout() { console.line - "$@"; }

console.stderr() { printf '%s\n' "$*" >&2; }

# 非交互输出保护：忽略 SIGPIPE；stdout 不是终端、也不是调用方显式 `> file` 时，
# 把 stdout 与 stderr 都追加进指定日志文件。文件与轮转由调用方（log.sh）决定。
console.epipe.init() { # <日志文件>
  trap '' PIPE
  [ -t 1 ] && return 0
  # 显式重定向到普通文件时不抢调用方的输出
  [ -f /dev/stdout ] && return 0
  [ -d "${1%/*}" ] || mkdir -p "${1%/*}" 2> /dev/null
  exec >> "$1" 2>&1
}
