#!/usr/bin/env bash
# layer.sh - 分层目录查找：用户层优先覆盖内置层的命名目录

# <名字> <标记文件（空 = 只要目录存在）> <根目录...>：按顺序查找，结果写 REPLY
layer_find() {
  local name="${1:-}" marker="${2:-}" root dir
  REPLY=""
  shift 2 || return 1
  case "$name" in '' | */* | *..*) return 1 ;; esac
  for root in "$@"; do
    [ -n "$root" ] || continue
    dir="${root%/}/$name"
    [ -d "$dir" ] || continue
    if [ -n "$marker" ] && [ ! -f "$dir/$marker" ]; then continue; fi
    REPLY="$dir"
    return 0
  done
  return 1
}

# <标记文件（空 = 只要目录存在）> <根目录...>：合并各层目录名，排序去重
layer_list() {
  local marker="${1:-}" root dir
  shift || true
  local -a names=()
  for root in "$@"; do
    [ -d "$root" ] || continue
    for dir in "$root"/*/; do
      [ -d "$dir" ] || continue
      dir="${dir%/}"
      if [ -n "$marker" ] && [ ! -f "$dir/$marker" ]; then continue; fi
      names+=("${dir##*/}")
    done
  done
  [ "${#names[@]}" -gt 0 ] || return 0
  printf '%s\n' "${names[@]}" | sort -u
}
