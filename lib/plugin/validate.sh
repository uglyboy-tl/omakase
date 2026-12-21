#!/usr/bin/env bash
# plugin/validate.sh - 插件完整校验：字段 / toggle / polybar / defaults / bin / 符号链接
#
# 被 info 和 enable 用；run/toggle/menu/paths/list 不需要校验，不加载这个文件。
# 内建检查先跑，4 个外部检查并行。

import plugin/registry plugin/toggle

# <id>：完整校验，问题一行一条写到 stdout，返回 0=通过
# 内建检查先跑，4 个外部检查并行（toggle requires / grep polybar / grep defaults / find 符号链接）
plugin_validate() {
  local id="${1:-}" dir fd i name bin
  if ! plugin_find "$id"; then
    printf '找不到插件目录：%s\n' "$id"
    return 1
  fi
  dir="$_PLUGIN_DIR"
  plugin_field name
  name="$_PLUGIN_FIELD"
  plugin_field bin
  bin="$_PLUGIN_FIELD"

  local problems=""
  case "$_PLUGIN_ID" in
    omakase*) problems+="id 不能占用保留前缀 omakase：$_PLUGIN_ID"$'\n' ;;
    '' | *[!A-Za-z0-9._-]* | [!A-Za-z0-9]*) problems+="id 只能用字母数字与 . _ -（且不以符号开头）：$_PLUGIN_ID"$'\n' ;;
  esac
  [ -n "$name" ] || problems+="缺少必填字段 name"$'\n'
  if [ -n "$bin" ]; then
    case "$bin" in
      */* | *..*) problems+="bin 只能是插件目录内的文件名"$'\n' ;;
      *) [ -x "$dir/$bin" ] || problems+="bin 不可执行：$bin"$'\n' ;;
    esac
  fi

  local -a fds=() labels=() got=()
  if [ -x "$dir/toggle" ]; then
    exec {fd}< <(
      timeout "$_PLUGIN_TOGGLE_TIMEOUT" "$dir/toggle" requires < /dev/null > /dev/null 2>&1
      echo $?
    )
    fds+=("$fd")
    labels+=("toggle")
    unset fd
  elif [ -f "$dir/toggle" ]; then
    problems+="toggle 不可执行"$'\n'
  fi
  if [ -f "$dir/polybar.ini" ]; then
    exec {fd}< <(
      grep -q '^\[module/' "$dir/polybar.ini" 2> /dev/null
      echo $?
    )
    fds+=("$fd")
    labels+=("polybar")
    unset fd
  fi
  if [ -f "$dir/defaults.conf" ]; then
    exec {fd}< <(grep -vE '^[[:space:]]*(#|$)' "$dir/defaults.conf" | grep -vE '^[^=]+=' | head -n1)
    fds+=("$fd")
    labels+=("defaults")
    unset fd
  fi
  exec {fd}< <(find "$dir" -name .git -prune -o -type l -print -quit 2> /dev/null)
  fds+=("$fd")
  labels+=("symlink")
  unset fd

  for i in "${!fds[@]}"; do
    fd="${fds[i]}"
    mapfile -t got <&"$fd"
    exec {fd}<&-
    case "${labels[i]}" in
      toggle) [ "${got[0]:-1}" = 0 ] || problems+="toggle requires 返回非 0 或超过 0.1s"$'\n' ;;
      polybar) [ "${got[0]:-1}" = 0 ] || problems+="polybar.ini 里没有任何 [module/...] 段落"$'\n' ;;
      defaults) [ -z "${got[0]:-}" ] || problems+="defaults.conf 里这一行不是 key=value：${got[0]}"$'\n' ;;
      symlink) [ -z "${got[0]:-}" ] || problems+="插件目录里不允许出现符号链接：${got[0]}"$'\n' ;;
    esac
  done

  [ -z "$problems" ] || printf '%s' "$problems"
  [ -z "$problems" ]
}
