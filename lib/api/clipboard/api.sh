#!/usr/bin/env bash
# api/clipboard/api.sh - 写剪贴板。后端目前只有 xclip；换后端只改 clipboard_put 一处。

import core/args
import core/console plugin/alias requires

clipboard_put() {
  local mime="$1" src="${2-}" cmd=""
  requires_check_self || return 1
  cmd="${REQUIRES_COMMANDS[0]:-}"
  [ -n "$cmd" ] || return 1
  # 后端会 fork 一个后台进程持有选区；它继承了 stdout 的话，
  # 调用方（如 $(omakase clipboard …)）会一直等管道 EOF。所以断开 stdout/stderr。
  if [ -z "$src" ]; then
    "$cmd" -selection clipboard -t "$mime" > /dev/null 2>&1
  else
    "$cmd" -selection clipboard -t "$mime" < "$src" > /dev/null 2>&1
  fi
}

clipboard_cli() {
  plugin_alias_exec clipboard "$@" && return 0
  local mime="" src=""
  args.init "把文件内容写进剪贴板"
  args.add_options "type" "t" "内容类型（MIME），默认 text/plain" "VALUE"
  args.add_options "ARG" "file" "源文件；不给就从 stdin 读"
  args.add_options "NOTICE" "不给文件就把 stdin 的内容写进去"
  args.add_options "EXAMPLE" "-t image/png shot.png" "把 PNG 放进剪贴板"
  args.process "$@"
  args.get.into mime "-t" "--type" || mime=text/plain
  [ -n "$mime" ] || mime=text/plain
  local _args_name
  args.args _args_name
  declare -n pos="$_args_name"
  src="${pos[0]:-}"
  if [ -n "$src" ] && [ ! -r "$src" ]; then
    console.stderr "omakase clipboard: 读不到文件 $src"
    return 1
  fi
  # 键位触发时调用方看不到 stderr，所以同时发桌面通知
  if ! clipboard_put "$mime" "$src"; then
    omakase notify -e '剪贴板不可用：没有后端（跑一次 omakase doctor 看缺什么）' 2> /dev/null
    return 1
  fi
}
