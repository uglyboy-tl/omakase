#!/usr/bin/env bash
# plugin/registry.sh - 插件目录 / 字段 / 启停状态：插件发现与身份的唯一来源

# 路径走 core/path，同进程求值（不 fork，输出变量回传）
import core/path plugin/deps

path.config_dir _PLUGIN_CONFIG_DIR
path.state_dir _PLUGIN_STATE_ROOT
_PLUGIN_REPO_DIR="${PLUGINS_REPO_DIR:-${OMAKASE_PLUGIN_REPO_DIR:-${OMAKASE_HOME:-}/plugins}}"
_PLUGIN_USER_DIR="${PLUGINS_USER_DIR:-${OMAKASE_PLUGIN_USER_DIR:-$_PLUGIN_CONFIG_DIR/plugins}}"
_PLUGIN_ENABLED_CONF="${PLUGINS_CONF:-$_PLUGIN_CONFIG_DIR/plugins.conf}"
_PLUGIN_STATE_DIR="${PLUGIN_TOGGLE_DIR:-$_PLUGIN_STATE_ROOT/plugins}"
_PLUGIN_OUT_POLYBAR="${PLUGINS_POLYBAR_OUT:-$_PLUGIN_CONFIG_DIR/polybar/plugins.ini}"
_PLUGIN_OUT_SXHKD="${PLUGINS_SXHKD_OUT:-$_PLUGIN_CONFIG_DIR/hooks/plugins.sxhkd}"
declare -g _PLUGIN_DIR="" _PLUGIN_CONF="" _PLUGIN_FIRST_PARTY=0 _PLUGIN_ID=""
declare -g _PLUGIN_FIELD="" _PLUGIN_STATE="" _PLUGIN_BAD=""
declare -ga _PLUGIN_ENABLED_CACHE=()
declare -g _PLUGIN_ENABLED_CACHE_LOADED=0
declare -ga _PLUGIN_LINES=()
declare -gA _PLUGIN_FIELDS=()

# 读 plugin.conf 到行/字段缓存（不校验 id）
_plugin_lines_load() { # <plugin.conf>
  local line key
  _PLUGIN_LINES=()
  _PLUGIN_FIELDS=()
  mapfile -t _PLUGIN_LINES 2> /dev/null < "$1" || return 1
  for line in "${_PLUGIN_LINES[@]}"; do
    case "$line" in
      [!=]*=*) ;;
      *) continue ;;
    esac
    key="${line%%=*}"
    _PLUGIN_FIELDS["$key"]="${line#*=}"
  done
}

# <dir>：读取 plugin.conf 到字段缓存（不校验 id）
plugin_fields_load() {
  _plugin_lines_load "$1/plugin.conf"
}

# <key>：从字段缓存取值写进 _PLUGIN_FIELD；没有则为空
# 同名行后者覆盖（配置不该重复写，这里只是容错）
plugin_field() {
  _PLUGIN_FIELD="${_PLUGIN_FIELDS[$1]-}"
}

# 从 _PLUGIN_LINES 解析 id（设置 _PLUGIN_ID）；没有返回 1
# 与 plugin_field 的区别：id 首次出现就定（后面再写也不改身份）
_plugin_parse_id() {
  local line
  _PLUGIN_ID=""
  for line in "${_PLUGIN_LINES[@]}"; do
    case "$line" in
      id=*)
        _PLUGIN_ID="${line#id=}"
        return 0
        ;;
    esac
  done
  return 1
}

# <id>：设置 _PLUGIN_DIR / _PLUGIN_CONF / _PLUGIN_FIRST_PARTY / _PLUGIN_LINES
# 用户目录先试 <id> 直拼，再回退遍历（用户可能改目录名）；仓库目录约定 id = 目录名，直接读。
plugin_find() {
  local id="$1" dir
  _PLUGIN_DIR=""
  _PLUGIN_CONF=""
  _PLUGIN_ID=""
  _PLUGIN_FIRST_PARTY=0
  _PLUGIN_LINES=()
  _PLUGIN_FIELDS=()
  case "$id" in
    '' | *[!A-Za-z0-9._-]* | [!A-Za-z0-9]*) return 1 ;;
  esac

  if _plugin_lines_load "$_PLUGIN_USER_DIR/$id/plugin.conf" &&
    _plugin_parse_id && [ "$_PLUGIN_ID" = "$id" ]; then
    _PLUGIN_DIR="$_PLUGIN_USER_DIR/$id"
    _PLUGIN_CONF="$_PLUGIN_USER_DIR/$id/plugin.conf"
    return 0
  fi
  for dir in "$_PLUGIN_USER_DIR"/*/; do
    _plugin_lines_load "${dir}plugin.conf" || continue
    _plugin_parse_id || continue
    [ "$_PLUGIN_ID" = "$id" ] || continue
    _PLUGIN_DIR="${dir%/}"
    _PLUGIN_CONF="${dir}plugin.conf"
    return 0
  done
  if _plugin_lines_load "$_PLUGIN_REPO_DIR/$id/plugin.conf" &&
    _plugin_parse_id && [ "$_PLUGIN_ID" = "$id" ]; then
    _PLUGIN_DIR="$_PLUGIN_REPO_DIR/$id"
    _PLUGIN_CONF="$_PLUGIN_REPO_DIR/$id/plugin.conf"
    _PLUGIN_FIRST_PARTY=1
    return 0
  fi
  return 1
}

# 读 <dir>/plugin.conf 并校验 id：成功写 _PLUGIN_ID，失败写 _PLUGIN_BAD
plugin_read_dir() { # <dir>
  _PLUGIN_ID=""
  _PLUGIN_BAD="plugin.conf 里没有有效 id"
  _plugin_lines_load "$1/plugin.conf" || return 1
  _plugin_parse_id || return 1
  case "$_PLUGIN_ID" in
    '' | *[!A-Za-z0-9._-]* | [!A-Za-z0-9]*)
      _PLUGIN_BAD="id 只能用字母数字与 . _ -，且不以符号开头：$_PLUGIN_ID"
      return 1
      ;;
  esac
  _PLUGIN_BAD=""
  return 0
}

# 遍历仓库 + 用户插件目录：内置在前（目录顺序），用户在后（同 id 覆盖内置）
# 每行 id<TAB>dir<TAB>first_party<TAB>；坏目录由 doctor 单独检查。
plugin_scan_dirs() {
  local dir id
  local -A row_of=() emitted=()
  local -a ids=()

  # 先收集用户目录：同名覆盖内置，并留到最后输出
  for dir in "$_PLUGIN_USER_DIR"/*/; do
    [ -d "$dir" ] || continue
    plugin_read_dir "$dir" || continue
    [ -n "${row_of[$_PLUGIN_ID]:-}" ] && continue
    row_of[$_PLUGIN_ID]="${dir%/}"
    ids+=("$_PLUGIN_ID")
  done

  # 内置：直接扫目录；被用户覆盖的同 id 就在原位置输出用户版
  for dir in "$_PLUGIN_REPO_DIR"/*/; do
    [ -d "$dir" ] || continue
    plugin_read_dir "$dir" || continue
    [ -z "${emitted[$_PLUGIN_ID]:-}" ] || continue
    emitted[$_PLUGIN_ID]=1
    if [ -n "${row_of[$_PLUGIN_ID]:-}" ]; then
      printf '%s\t%s\t0\t\n' "$_PLUGIN_ID" "${row_of[$_PLUGIN_ID]}"
    else
      printf '%s\t%s\t1\t\n' "$_PLUGIN_ID" "${dir%/}"
    fi
  done

  # 用户插件按 plugins.conf 的 enabled 顺序排，其余按目录名
  plugin_enabled_load
  for id in "${_PLUGIN_ENABLED_CACHE[@]}"; do
    [ -n "${row_of[$id]:-}" ] && [ -z "${emitted[$id]:-}" ] || continue
    emitted[$id]=1
    printf '%s\t%s\t0\t\n' "$id" "${row_of[$id]}"
  done
  for id in "${ids[@]}"; do
    [ -n "${emitted[$id]:-}" ] && continue
    printf '%s\t%s\t0\t\n' "$id" "${row_of[$id]}"
  done
}
# 启用列表读入缓存：scan / 查询 / doctor 共用，不能每次重读 plugins.conf
plugin_enabled_load() {
  [ "$_PLUGIN_ENABLED_CACHE_LOADED" = 1 ] && return 0
  _PLUGIN_ENABLED_CACHE_LOADED=1
  _PLUGIN_ENABLED_CACHE=()
  local line
  if [ -f "$_PLUGIN_ENABLED_CONF" ]; then
    while IFS= read -r line; do
      case "$line" in
        enabled=*)
          read -r -a _PLUGIN_ENABLED_CACHE <<< "${line#enabled=}"
          break
          ;;
      esac
    done < "$_PLUGIN_ENABLED_CONF"
  fi
}

# <id>：第三方是否在启用列表里
plugin_enabled() {
  local want="$1" id
  plugin_enabled_load
  for id in "${_PLUGIN_ENABLED_CACHE[@]}"; do
    [ "$id" = "$want" ] && return 0
  done
  return 1
}

# <id...>：写 plugins.conf 启用列表并刷新缓存（id 顺序即用户插件输出顺序）
plugin_enabled_save() {
  local enabled_ids="" one tmp
  for one in "$@"; do
    [ -n "$one" ] && enabled_ids="${enabled_ids:+${enabled_ids} }$one"
  done
  mkdir -p "$(dirname "$_PLUGIN_ENABLED_CONF")" || return 1
  tmp="$(mktemp "$_PLUGIN_ENABLED_CONF.XXXXXX")" || return 1
  {
    printf '# omakase 插件启用列表（omakase plugin enable/disable 维护）\n'
    printf 'enabled=%s\n' "$enabled_ids"
  } > "$tmp" || {
    rm -f "$tmp"
    return 1
  }
  mv -f "$tmp" "$_PLUGIN_ENABLED_CONF" || return 1
  read -r -a _PLUGIN_ENABLED_CACHE <<< "$enabled_ids"
  _PLUGIN_ENABLED_CACHE_LOADED=1
}

# <id>：仓库里有没有这个 id（用户目录的覆盖版也算第一方）
plugin_bundled() {
  [ -f "$_PLUGIN_REPO_DIR/$1/plugin.conf" ]
}

# <id> <first_party>：含用户目录覆盖版的第一方判定（菜单常驻、静态装配、状态显示共用这一份）
plugin_is_first_party() {
  [ "$2" = 1 ] || plugin_bundled "$1"
}

# <id> <first_party> [requires]：bundled / enabled / disabled / blocked（缺依赖）
# 不给 requires 时从已加载的 plugin.conf 取
plugin_state() {
  local req="${3:-}"
  if [ $# -lt 3 ]; then
    plugin_field requires
    req="$_PLUGIN_FIELD"
  fi
  if ! plugin_deps_missing "$req"; then
    _PLUGIN_STATE="blocked"
  elif plugin_is_first_party "$1" "$2"; then
    _PLUGIN_STATE="bundled"
  elif plugin_enabled "$1"; then
    _PLUGIN_STATE="enabled"
  else
    _PLUGIN_STATE="disabled"
  fi
}

# 输出 id<TAB>dir：第一方 + 已启用的第三方（装配产物与键位的作用范围）
# 同时填充 PLUGIN_ACTIVE_DIRS，同进程取值可写 `plugin_active_dirs > /dev/null` 后读数组
declare -ga PLUGIN_ACTIVE_DIRS=()
plugin_active_dirs() {
  PLUGIN_ACTIVE_DIRS=()
  local id dir fp
  while IFS=$'\t' read -r id dir fp _; do
    plugin_is_first_party "$id" "$fp" || plugin_enabled "$id" || continue
    PLUGIN_ACTIVE_DIRS+=("$dir")
    printf '%s\t%s\n' "$id" "$dir"
  done < <(plugin_scan_dirs)
}

# 输出 id<TAB>dir：已启用的第三方（合并进 polybar/sxhkd 生成物的范围；第一方走静态装配）
plugin_merged_dirs() {
  local id dir fp
  while IFS=$'\t' read -r id dir fp _; do
    plugin_is_first_party "$id" "$fp" && continue
    plugin_enabled "$id" || continue
    printf '%s\t%s\n' "$id" "$dir"
  done < <(plugin_scan_dirs)
}

# <id>：第三方必须已启用，否则报到 stderr 并返回 1（调用方先 plugin_find）
plugin_require_enabled() {
  plugin_is_first_party "$1" "$_PLUGIN_FIRST_PARTY" && return 0
  plugin_enabled "$1" && return 0
  printf '%s 插件未启用（omakase plugin enable %s）\n' "$1" "$1" >&2
  return 1
}
