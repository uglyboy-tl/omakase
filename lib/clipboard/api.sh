#!/usr/bin/env bash
# clipboard/api.sh - 写剪贴板。后端目前只有 xclip；换后端只改 clipboard_put 一处。

import core/args
import core/console

clipboard_put() { # <mime> <文件>：文件为空表示从 stdin 读
  local mime="$1" src="$2"
  command -v xclip >/dev/null 2>&1 || return 1
  # xclip 会 fork 一个后台进程持有选区；它继承了 stdout 的话，
  # 调用方（如 $(omakase clipboard …)）会一直等管道 EOF。所以断开 stdout/stderr。
  if [ -z "$src" ]; then
    xclip -selection clipboard -t "$mime" >/dev/null 2>&1
  else
    xclip -selection clipboard -t "$mime" < "$src" >/dev/null 2>&1
  fi
}

# omakase clipboard [-t <mime>] [文件]（不给文件就从 stdin 读）
clipboard_cli() {
  local mime src
  args.init "把文件内容写进剪贴板"
  args.add_options "type" "t" "内容类型（MIME），默认 text/plain" "VALUE"
  args.add_options "ARG" "file" "源文件；不给就从 stdin 读"
  args.add_options "NOTICE" "不给文件就把 stdin 的内容写进去"
  args.add_options "EXAMPLE" "-t image/png shot.png" "把 PNG 放进剪贴板"
  args.process "$@"
  mime="$(args.get "-t" "--type")" || mime=text/plain
  [ -n "$mime" ] || mime=text/plain
  # shellcheck disable=SC2155 # nameref 拆两句会变成给目标赋值
  declare -n pos=$(args.args)
  src="${pos[0]:-}"
  if [ -n "$src" ] && [ ! -r "$src" ]; then
    console.stderr "omakase clipboard: 读不到文件 $src"
    return 1
  fi
  # 键位触发时调用方看不到 stderr，所以同时发桌面通知
  if ! clipboard_put "$mime" "$src"; then
    omakase notify -e '剪贴板不可用：没有后端（跑一次 omakase doctor 看缺什么）' 2>/dev/null
    return 1
  fi
}
