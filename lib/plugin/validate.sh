#!/usr/bin/env bash
# plugin/validate.sh - 插件完整校验：字段 / toggle / polybar / defaults / bin / 符号链接
#
# 被 info 和 enable 用；run/toggle/menu/paths/list 不需要校验，不加载这个文件。
# 内建检查先跑，4 个外部检查并行。

import plugin/registry plugin/toggle plugin/alias

# <id> <path>：depends 图里能否从当前路径走回重复节点（只查已存在插件，缺失插件留给运行期 blocked）
_plugin_validate_dep_cycle() {
  local id="$1" path="$2" raw="${3:-0}" dep
  _plugin_meta_load "$id" "$raw" || return 1
  for dep in ${_PLUGIN_META_DEPENDS[$id]-}; do
    [[ " $path " == *" $dep "* ]] && return 0
    _plugin_validate_dep_cycle "$dep" "$path $dep" && return 0
  done
  return 1
}

# <a|b> <b|a>：依赖组按 `|` 拆开后集合等价
_plugin_requires_group_equiv() {
  local IFS='|' x
  local -a aa=() bb=()
  local -A seen=()
  read -r -a aa <<< "$1"
  read -r -a bb <<< "$2"
  [ "${#aa[@]}" = "${#bb[@]}" ] || return 1
  for x in "${aa[@]}"; do seen["$x"]=1; done
  for x in "${bb[@]}"; do
    [ -n "${seen[$x]+x}" ] || return 1
    unset 'seen[$x]'
  done
  return 0
}

# <id>：完整校验，问题一行一条写到 stdout，返回 0=通过
# 内建检查先跑，4 个外部检查并行（toggle requires / grep polybar / grep defaults / find 符号链接）
plugin_validate() { # <id> [raw]
  local id="${1:-}" raw="${2:-}" dir fd i name bin requires depends dep alias self=0 raw_flag=0
  [ "$raw" = raw ] && raw_flag=1
  if [ "$raw_flag" = 1 ]; then
    plugin_find_raw "$id" || {
      printf '找不到插件目录：%s\n' "$id"
      return 1
    }
  elif ! plugin_find "$id"; then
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
  plugin_field requires
  requires="$_PLUGIN_FIELD"
  plugin_field depends
  depends="$_PLUGIN_FIELD"
  for dep in $depends; do
    case "$dep" in
      '' | *[!A-Za-z0-9._-]* | [!A-Za-z0-9]*)
        problems+="depends 里有非法插件 id：$dep"$'\n'
        ;;
      "$_PLUGIN_ID")
        problems+="depends 不能依赖自己：$dep"$'\n'
        self=1
        ;;
    esac
  done
  if [ "$self" = 0 ] && [ -n "$depends" ] && _plugin_validate_dep_cycle "$_PLUGIN_ID" "$_PLUGIN_ID" "$raw_flag"; then
    problems+="depends 存在循环依赖"$'\n'
  fi
  if [ -n "$bin" ]; then
    case "$bin" in
      */* | *..*) problems+="bin 只能是插件目录内的文件名"$'\n' ;;
      *) [ -x "$dir/$bin" ] || problems+="bin 不可执行：$bin"$'\n' ;;
    esac
  fi
  plugin_field alias
  for alias in $_PLUGIN_FIELD; do
    plugin_alias_reserved "$alias" && problems+="alias 不能占用保留命令：$alias"$'\n'
  done

  local -a fds=() labels=() got=()
  if [ -x "$dir/toggle" ]; then
    exec {fd}< <(
      out="$(timeout "$_PLUGIN_TOGGLE_TIMEOUT" "$dir/toggle" requires < /dev/null 2> /dev/null)"
      rc=$?
      if [ "$rc" != 0 ]; then
        printf '__RC=%s\n' "$rc"
        exit 0
      fi
      printf '__OK\n%s\n' "$out"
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
      toggle)
        if [ "${got[0]:-}" != __OK ]; then
          problems+="toggle requires 返回非 0 或超过 ${_PLUGIN_TOGGLE_TIMEOUT}s"$'\n'
        else
          local tok req_group covered=0
          local -a toggle_groups=() words=()
          read -r -a words <<< "${got[*]:1}"
          for tok in "${words[@]}"; do
            [ "$tok" = @status ] && continue
            toggle_groups+=("$tok")
          done
          for tok in $requires; do
            covered=0
            for req_group in "${toggle_groups[@]}"; do
              if _plugin_requires_group_equiv "$tok" "$req_group"; then
                covered=1
                break
              fi
            done
            [ "$covered" = 1 ] || problems+="toggle requires 未覆盖插件依赖：$tok"$'\n'
          done
        fi
        ;;
      polybar) [ "${got[0]:-1}" = 0 ] || problems+="polybar.ini 里没有任何 [module/...] 段落"$'\n' ;;
      defaults) [ -z "${got[0]:-}" ] || problems+="defaults.conf 里这一行不是 key=value：${got[0]}"$'\n' ;;
      symlink) [ -z "${got[0]:-}" ] || problems+="插件目录里不允许出现符号链接：${got[0]}"$'\n' ;;
    esac
  done

  [ -z "$problems" ] || printf '%s' "$problems"
  [ -z "$problems" ]
}
