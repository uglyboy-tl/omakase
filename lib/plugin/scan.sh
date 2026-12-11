#!/usr/bin/env bash
# plugin/scan.sh - 插件目录与发现：目录位置、扫描、plugin.conf 解析、字段与依赖探测
# 目录的唯一定义在 lib/config.sh 的 OMAKASE_PLUGIN_*。

import config

# 去掉尾斜杠：下面用前缀比对判断"是不是第一方"，多一个斜杠就会全盘误判
PLUGINS_REPO_DIR="${PLUGINS_REPO_DIR:-${OMAKASE_PLUGIN_REPO_DIR%/}}"
PLUGINS_USER_DIR="${PLUGINS_USER_DIR:-${OMAKASE_PLUGIN_USER_DIR%/}}"
PLUGINS_CONF="${PLUGINS_CONF:-$(path.config_dir)/plugins.conf}"
PLUGINS_POLYBAR_OUT="${PLUGINS_POLYBAR_OUT:-$(path.config_dir)/polybar/plugins.ini}"
PLUGINS_SXHKD_OUT="${PLUGINS_SXHKD_OUT:-$(path.config_dir)/hooks/plugins.sxhkd}"

# 身份是 plugin.conf 里的 id，目录名可以随意改（用户重命名目录不影响插件）
declare -gA _PLUGIN_KV=() _PLUGIN_LOADED_ID=() _PLUGIN_DIR_BY_ID=()
declare -gA _PLUGIN_KINDS=() _PLUGIN_DEPS=() _PLUGIN_SHADOWED=()
declare -ga _PLUGIN_BAD_DIRS=()
_PLUGIN_SCANNED=0

plugin_id_valid() {
  case "$1" in
    '' | *[!A-Za-z0-9._-]* | [!A-Za-z0-9]*) return 1 ;;
  esac
  return 0
}

plugin_bin_inside_dir() {
  case "$1" in */* | *..*) return 1 ;; esac
  return 0
}

# 槽位由目录内容决定，不写进 plugin.conf：
#   有 polybar.ini → bar-widget；有非空 bindings.sxhkd → bindings；写了 menu_label → menu；
#   有可执行的 toggle → toggle
plugin_kinds() { # <id>：一行一个
  local dir kinds=""
  if [ -n "${_PLUGIN_KINDS[$1]+x}" ]; then
    [ -n "${_PLUGIN_KINDS[$1]}" ] && printf '%s' "${_PLUGIN_KINDS[$1]}"
    return 0
  fi
  dir="$(plugin_dir "$1")" || return 0
  [ -f "$dir/polybar.ini" ] && kinds+="bar-widget"$'\n'
  [ -s "$dir/bindings.sxhkd" ] && kinds+="bindings"$'\n'
  [ -x "$dir/toggle" ] && kinds+="toggle"$'\n'
  [ -n "$(plugin_field "$1" menu_label)" ] && kinds+="menu"$'\n'
  _PLUGIN_KINDS["$1"]="$kinds"
  [ -n "$kinds" ] && printf '%s' "$kinds"
  return 0
}

plugin_kinds_has() {
  plugin_kinds "$1" > /dev/null
  case $'\n'"${_PLUGIN_KINDS[$1]:-}" in
    *$'\n'"$2"$'\n'*) return 0 ;;
  esac
  return 1
}
_kv_parse() {
  local line k v
  [ -f "$1" ] || return 1
  while IFS= read -r line; do
    case "$line" in '' | '#'*) continue ;; esac
    case "$line" in *=*) ;; *) continue ;; esac
    k="${line%%=*}"
    k="${k//[[:space:]]/}"
    [ -n "$k" ] || continue
    v="${line#*=}"
    v="${v#"${v%%[![:space:]]*}"}"
    v="${v%"${v##*[![:space:]]}"}"
    printf '%s=%s\n' "$k" "$v"
  done < "$1"
}

# 扫描阶段还不知道 id，不能走 plugin_dir；不 fork，_kv_get 走 $( ) 的地方已经够多了
_kv_read_var() {
  local -n _kv_out="$3"
  _kv_out=""
  local line k v
  [ -f "$1" ] || return 1
  while IFS= read -r line; do
    case "$line" in '' | '#'*) continue ;; esac
    case "$line" in *=*) ;; *) continue ;; esac
    k="${line%%=*}"
    k="${k//[[:space:]]/}"
    [ "$k" = "$2" ] || continue
    v="${line#*=}"
    v="${v#"${v%%[![:space:]]*}"}"
    v="${v%"${v##*[![:space:]]}"}"
    _kv_out="$v"
    return 0
  done < "$1"
  return 1
}

_kv_get() {
  local kv
  while IFS= read -r kv; do
    [ "${kv%%=*}" = "$2" ] && {
      printf '%s' "${kv#*=}"
      return 0
    }
  done < <(_kv_parse "$1")
  return 1
}

# 有 plugin.conf 但 id 缺失/非法的目录记进 _PLUGIN_BAD_DIRS，由 doctor / plugin list 报出来
plugin_scan() {
  [ "$_PLUGIN_SCANNED" = 1 ] && return 0
  _PLUGIN_SCANNED=1
  local root path id
  for root in "$PLUGINS_USER_DIR" "$PLUGINS_REPO_DIR"; do
    [ -d "$root" ] || continue
    for path in "$root"/*/; do
      [ -f "${path}plugin.conf" ] || continue
      # 直接读进变量：每个目录一次 $( ) 的话本机约 10ms，7 个插件就 70ms
      id=""
      _kv_read_var "${path}plugin.conf" id id || true # 可能合法地取不到（没写 id）
      if [ -z "$id" ]; then
        _PLUGIN_BAD_DIRS+=("${path%/}（plugin.conf 里没有有效 id）")
        continue
      fi
      if ! plugin_id_valid "$id"; then
        _PLUGIN_BAD_DIRS+=("${path%/}（id 只能用字母数字与 . _ -，且不以符号开头：$id）")
        continue
      fi
      if [ -n "${_PLUGIN_DIR_BY_ID[$id]:-}" ]; then
        _PLUGIN_SHADOWED["$id"]=1
        continue
      fi
      _PLUGIN_DIR_BY_ID[$id]="${path%/}"
    done
  done
}

plugin_bad_dirs() {
  plugin_scan
  [ "${#_PLUGIN_BAD_DIRS[@]}" -eq 0 ] || printf '%s\n' "${_PLUGIN_BAD_DIRS[@]}"
}

plugin_ids() {
  plugin_scan
  [ "${#_PLUGIN_DIR_BY_ID[@]}" -gt 0 ] || return 0
  printf '%s\n' "${!_PLUGIN_DIR_BY_ID[@]}" | sort
}

plugin_dir() {
  local id="$1"
  [ -n "$id" ] || return 1
  case "$id" in */* | *..*) return 1 ;; esac
  plugin_scan
  [ -n "${_PLUGIN_DIR_BY_ID[$id]:-}" ] || return 1
  printf '%s' "${_PLUGIN_DIR_BY_ID[$id]}"
}

# 随仓库分发、静态装配；用户目录里的同 id 覆盖算第三方
plugin_first_party() {
  case "$(plugin_dir "$1")" in
    "$PLUGINS_REPO_DIR"/*) return 0 ;;
  esac
  return 1
}

plugin_shadows_first_party() {
  plugin_scan
  [ -n "${_PLUGIN_SHADOWED[${1:-}]:-}" ]
}

plugin_conf_load() { # <id>：填进 _PLUGIN_KV[id/key]
  local id="$1" dir line k v
  [ -n "${_PLUGIN_LOADED_ID[$id]:-}" ] && return 0
  plugin_scan
  dir="${_PLUGIN_DIR_BY_ID[$id]:-}"
  [ -n "$dir" ] || return 1
  [ -f "$dir/plugin.conf" ] || return 1
  # 就地解析：< <(_kv_parse) 每个插件一次 fork，7 个插件就要 70ms
  while IFS= read -r line; do
    case "$line" in '' | '#'*) continue ;; esac
    case "$line" in *=*) ;; *) continue ;; esac
    k="${line%%=*}"
    k="${k//[[:space:]]/}"
    [ -n "$k" ] || continue
    v="${line#*=}"
    v="${v#"${v%%[![:space:]]*}"}"
    v="${v%"${v##*[![:space:]]}"}"
    _PLUGIN_KV["$id/$k"]="$v"
  done < "$dir/plugin.conf"
  _PLUGIN_LOADED_ID[$id]=1
}

plugin_field() {
  plugin_conf_load "$1" || return 0
  printf '%s' "${_PLUGIN_KV["$1/$2"]:-}"
}

plugin_missing_deps() { # <id>：空格分隔的缺失依赖组，组内 `a|b` 表示任一即可
  [ -n "${_PLUGIN_DEPS[$1]+x}" ] && {
    printf '%s' "${_PLUGIN_DEPS[$1]}"
    return 0
  }
  local group alt missing=""
  for group in $(plugin_field "$1" requires); do
    local found=0
    # shellcheck disable=SC2206  # 依赖组按 | 拆开是这里的本意
    local -a alts=(${group//|/ })
    for alt in "${alts[@]}"; do
      command -v "$alt" > /dev/null 2>&1 && {
        found=1
        break
      }
    done
    [ "$found" = 1 ] || missing="${missing:+$missing }$group"
  done
  _PLUGIN_DEPS["$1"]="$missing"
  printf '%s' "$missing"
}
