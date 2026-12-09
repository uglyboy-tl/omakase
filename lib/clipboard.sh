#!/usr/bin/env bash
# clipboard.sh - 写剪贴板。后端目前只有 xclip；换后端只改 clipboard_put 一处。

[[ -n "${_CLIPBOARD_LOADED:-}" ]] && return 0
_CLIPBOARD_LOADED=1

clipboard_put() { # <mime> <文件|->：`-` 表示从 stdin 读
  local mime="$1" src="$2"
  command -v xclip >/dev/null 2>&1 || return 1
  # xclip 会 fork 一个后台进程持有选区；它继承了 stdout 的话，
  # 调用方（如 $(omakase clipboard …)）会一直等管道 EOF。所以断开 stdout/stderr。
  if [ "$src" = "-" ]; then
    xclip -selection clipboard -t "$mime" >/dev/null 2>&1
  else
    xclip -selection clipboard -t "$mime" < "$src" >/dev/null 2>&1
  fi
}
