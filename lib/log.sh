#!/usr/bin/env bash
# log.sh - 落文件的日志：用户单元的 stdout/stderr 不进 journal（实测 `journalctl --user -u` 为空），
# 所以常驻进程自己写 $XDG_STATE_HOME/omakase/logs/<名字>.log，并做按大小轮转。

import core/path core/console

OMAKASE_LOG_DIR="${OMAKASE_LOG_DIR:-$(path.log_dir)}"

log.path() { printf '%s/%s.log\n' "$OMAKASE_LOG_DIR" "$1"; }

# 把 stdout/stderr 接到日志文件：脚本被键位或 polybar 拉起时，stdout 往往是一个
# 已关闭的管道，直接写会 EPIPE（`set -e` 下直接中断）。写不写由 core/console.sh 判断，
# 这里只决定「写到哪个文件」并先轮转一次。名字默认取脚本名（去掉 .sh）。
log.redirect() { # [名字]
  local name="${1:-$(basename "${0:-script}" .sh)}" file
  file="$(log.path "$name")"
  log.trim "$file"
  console.epipe.init "$file"
}

# 超过 max 就只留尾部 keep 字节。按字节切会切坏多字节字符，所以丢掉被切开的首行。
log.trim() { # <路径> [上限 262144] [保留 131072]
  local file="$1" max="${2:-262144}" keep="${3:-131072}" size keep_file
  [ -f "$file" ] || return 0
  size="$(stat -c %s "$file" 2>/dev/null)" || return 0
  [ "$size" -gt "$max" ] || return 0

  keep_file="$file.trim"
  tail -c "$keep" "$file" | tail -n +2 > "$keep_file" 2>/dev/null ||
    { rm -f "$keep_file"; return 0; }
  # 尾部没有换行时上面会得到空文件（丢首行等于全丢），退回硬截
  [ -s "$keep_file" ] || tail -c "$keep" "$file" > "$keep_file" 2>/dev/null
  # 原地覆盖而不是 mv：换 inode 会让持有旧 FD 的进程写进已删除文件
  cat "$keep_file" > "$file" || { rm -f "$keep_file"; return 0; }
  rm -f "$keep_file"
}

log.write() { # <名字> <消息...>
  local name="$1" file stamp
  shift
  file="$(log.path "$name")"       # 路径格式只有 log.path 一处
  printf -v stamp '%(%F %T)T' -1   # 内建取时间，不 fork `date`

  [ -d "$OMAKASE_LOG_DIR" ] || mkdir -p "$OMAKASE_LOG_DIR" 2>/dev/null
  # 只有已经存在才可能超限，省一次 stat
  if [ -f "$file" ]; then log.trim "$file"; fi
  # 写日志失败（磁盘满 / 权限）不中断调用方：常驻进程因为写不了日志而死掉更糟
  console.line "$file" "$stamp" "$@" 2>/dev/null || true
}
