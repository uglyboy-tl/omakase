#!/usr/bin/env bash
# log.sh - 落文件的日志：用户单元的 stdout/stderr 不进 journal（实测 `journalctl --user -u` 为空），
# 所以常驻进程自己写 $XDG_STATE_HOME/omakase/logs/<名字>.log。

import core/path core/console

# 延迟到第一次落文件：模块级 $(path.log_dir) 会让只读命令也白 fork 一次
OMAKASE_LOG_DIR="${OMAKASE_LOG_DIR:-}"

_log_dir() {
  [ -n "$OMAKASE_LOG_DIR" ] || {
    # path.log_dir 同进程调用：它内部用 `: ${VAR:=}` 设好 SCRIPT_LOG_DIR，不 fork
    path.log_dir > /dev/null
    OMAKASE_LOG_DIR="$SCRIPT_LOG_DIR"
  }
}

log.path() {
  _log_dir
  printf '%s/%s.log\n' "$OMAKASE_LOG_DIR" "$1"
}

# 脚本被键位或 polybar 拉起时 stdout 往往是一个已关闭的管道，直接写会 EPIPE（`set -e` 下直接中断）。
log.redirect() {
  # 文件名用展开取，不 fork basename（菜单每打开一页都走这里）；显式传的 <名字> 也按同样规则去路径与 .sh
  local name="${1:-${0:-script}}" file
  name="${name##*/}"
  name="${name%.sh}"
  _log_dir
  file="$OMAKASE_LOG_DIR/$name.log"
  log.trim "$file"
  console.epipe.init "$file"
}

# 超过 max 就只留尾部 keep 字节。按字节切会切坏多字节字符，所以丢掉被切开的首行。
log.trim() { # <路径> [上限 262144] [保留 131072]
  local file="$1" max="${2:-262144}" keep="${3:-131072}" size keep_file
  [ -f "$file" ] || return 0
  size="$(stat -c %s "$file" 2> /dev/null)" || return 0
  [ "$size" -gt "$max" ] || return 0

  keep_file="$file.trim"
  tail -c "$keep" "$file" | tail -n +2 > "$keep_file" 2> /dev/null ||
    {
      rm -f "$keep_file"; return 0
    }
  # 尾部没有换行时上面会得到空文件（丢首行等于全丢），退回硬截
  [ -s "$keep_file" ] || tail -c "$keep" "$file" > "$keep_file" 2> /dev/null
  # 原地覆盖而不是 mv：换 inode 会让持有旧 FD 的进程写进已删除文件
  cat "$keep_file" > "$file" || {
    rm -f "$keep_file"; return 0
  }
  rm -f "$keep_file"
}

log.write() {
  _log_dir
  local name="$1" file stamp
  shift
  file="$(log.path "$name")"
  printf -v stamp '%(%F %T)T' -1 # 内建取时间，不 fork `date`

  [ -d "$OMAKASE_LOG_DIR" ] || mkdir -p "$OMAKASE_LOG_DIR" 2> /dev/null
  if [ -f "$file" ]; then log.trim "$file"; fi
  # 写日志失败（磁盘满 / 权限）不中断调用方：常驻进程因为写不了日志而死掉更糟
  console.line "$file" "$stamp" "$@" 2> /dev/null || true
}
