#!/usr/bin/env bash
# clipboard/api.sh - 写剪贴板。后端目前只有 xclip；换后端只改 clipboard_put 一处。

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

# omakase clipboard [-t <mime>] <文件|->
clipboard_cli() {
  local mime=text/plain src=""
  local usage='用法: omakase clipboard [-t <mime>] <文件|->'
  while [ $# -gt 0 ]; do
    case "$1" in
      -t | --type)
        if [ $# -lt 2 ]; then
          printf '%s\n' "$usage" >&2
          return 2
        fi
        mime="$2"
        shift 2
        ;;
      *)
        if [ -n "$src" ]; then
          printf '%s\n' "$usage" >&2
          return 2
        fi
        src="$1"
        shift
        ;;
    esac
  done
  if [ -z "$src" ]; then
    printf '%s\n' "$usage" >&2
    return 2
  fi
  if [ "$src" != "-" ] && [ ! -r "$src" ]; then
    printf 'omakase clipboard: 读不到文件 %s\n' "$src" >&2
    return 1
  fi
  # 键位触发时调用方看不到 stderr，所以同时发桌面通知
  if ! clipboard_put "$mime" "$src"; then
    omakase notify -e '剪贴板不可用：没有后端（跑一次 omakase doctor 看缺什么）' 2>/dev/null
    return 1
  fi
}
