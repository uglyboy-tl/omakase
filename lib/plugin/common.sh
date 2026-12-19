#!/usr/bin/env bash
# plugin/common.sh - 插件定位 / 字段 / 状态 / 依赖：各子命令共用的底层
#
# 调用方：run / toggle / query / info / list / manage / alias / doctor/plugin

# 路径走 core/path，同进程求值（不 fork，输出变量回传）
import core/path requires

path.config_dir _PLUGIN_CONFIG_DIR
path.state_dir _PLUGIN_STATE_ROOT
_PLUGIN_REPO_DIR="${PLUGINS_REPO_DIR:-${OMAKASE_PLUGIN_REPO_DIR:-${OMAKASE_HOME:-}/plugins}}"
_PLUGIN_USER_DIR="${PLUGINS_USER_DIR:-${OMAKASE_PLUGIN_USER_DIR:-$_PLUGIN_CONFIG_DIR/plugins}}"
_PLUGIN_ENABLED_CONF="${PLUGINS_CONF:-$_PLUGIN_CONFIG_DIR/plugins.conf}"
_PLUGIN_STATE_DIR="${PLUGIN_TOGGLE_DIR:-$_PLUGIN_STATE_ROOT/plugins}"
_PLUGIN_OUT_POLYBAR="${PLUGINS_POLYBAR_OUT:-$_PLUGIN_CONFIG_DIR/polybar/plugins.ini}"
_PLUGIN_OUT_SXHKD="${PLUGINS_SXHKD_OUT:-$_PLUGIN_CONFIG_DIR/hooks/plugins.sxhkd}"
# requires 只应快速返回依赖清单，不做探测/网络/设备查询；超时的当作实现不合规
_PLUGIN_TOGGLE_TIMEOUT="${TOGGLE_REQUIRES_TIMEOUT:-0.1}"
# status 可能查硬件（bluetoothctl/nmcli/xinput），卡住不能拖死 doctor/后台刷新
_PLUGIN_TOGGLE_STATUS_TIMEOUT="${TOGGLE_STATUS_TIMEOUT:-2}"

declare -g _PLUGIN_DIR="" _PLUGIN_CONF="" _PLUGIN_FIRST_PARTY=0 _PLUGIN_ID="" _PLUGIN_MISSING=""
declare -g _PLUGIN_FIELD="" _PLUGIN_STATE="" _PLUGIN_TOGGLE_REQUIRES_OUT="" _PLUGIN_BAD=""
declare -g _PLUGIN_TOGGLE_HAS_STATUS=0
declare -ga _PLUGIN_ENABLED_CACHE=()
declare -g _PLUGIN_ENABLED_CACHE_LOADED=0
declare -ga _PLUGIN_LINES=()

# <key>：从 _PLUGIN_LINES 取字段值写进 _PLUGIN_FIELD；没有则为空
# 同名行后者覆盖（配置不该重复写，这里只是容错）
plugin_field() {
  local line
  _PLUGIN_FIELD=""
  for line in "${_PLUGIN_LINES[@]}"; do
    case "$line" in
      "$1"=*) _PLUGIN_FIELD="${line#"$1"=}" ;;
    esac
  done
}

# 从 _PLUGIN_LINES 取 id（设置 _PLUGIN_ID）；没有返回 1
# 与 plugin_field 的区别：id 首次出现就定（后面再写也不改身份）
_plugin_lines_id() {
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
  case "$id" in
    '' | *[!A-Za-z0-9._-]* | [!A-Za-z0-9]*) return 1 ;;
  esac
  _PLUGIN_DIR=""
  _PLUGIN_CONF=""
  _PLUGIN_FIRST_PARTY=0
  _PLUGIN_LINES=()

  if mapfile -t _PLUGIN_LINES 2> /dev/null < "$_PLUGIN_USER_DIR/$id/plugin.conf" &&
    _plugin_lines_id && [ "$_PLUGIN_ID" = "$id" ]; then
    _PLUGIN_DIR="$_PLUGIN_USER_DIR/$id"
    _PLUGIN_CONF="$_PLUGIN_USER_DIR/$id/plugin.conf"
    return 0
  fi
  for dir in "$_PLUGIN_USER_DIR"/*/; do
    mapfile -t _PLUGIN_LINES 2> /dev/null < "${dir}plugin.conf" || continue
    _plugin_lines_id || continue
    [ "$_PLUGIN_ID" = "$id" ] || continue
    _PLUGIN_DIR="${dir%/}"
    _PLUGIN_CONF="${dir}plugin.conf"
    return 0
  done
  if mapfile -t _PLUGIN_LINES 2> /dev/null < "$_PLUGIN_REPO_DIR/$id/plugin.conf" &&
    _plugin_lines_id && [ "$_PLUGIN_ID" = "$id" ]; then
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
  _PLUGIN_LINES=()
  mapfile -t _PLUGIN_LINES 2> /dev/null < "$1/plugin.conf" || return 1
  _plugin_lines_id || return 1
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
  plugin_enabled "" || true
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
# <id>：第三方是否在启用列表里
# 进程内缓存：render/ui-keys/merged_ids 会按插件循环调用，不能每次重读 plugins.conf
plugin_enabled() {
  local want="$1" line id
  if [ "$_PLUGIN_ENABLED_CACHE_LOADED" = 0 ]; then
    _PLUGIN_ENABLED_CACHE_LOADED=1
    _PLUGIN_ENABLED_CACHE=()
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
  fi
  for id in "${_PLUGIN_ENABLED_CACHE[@]}"; do
    [ "$id" = "$want" ] && return 0
  done
  return 1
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
# 不给 requires 时从 _PLUGIN_LINES 取（调用方已 plugin_find 或 mapfile 过）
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

# <requires字符串>（空格分隔的依赖组）：缺失的组写进 _PLUGIN_MISSING，返回 0=齐全
plugin_deps_missing() {
  local group
  local -a groups=()
  _PLUGIN_MISSING=""
  read -r -a groups <<< "$1"
  for group in "${groups[@]}"; do
    requires_spec_present "cmd:$group" || _PLUGIN_MISSING="${_PLUGIN_MISSING:+$_PLUGIN_MISSING }$group"
  done
  [ -z "$_PLUGIN_MISSING" ]
}

# <依赖组...>：组内 `a|b` 任一存在即通过；与 requires 描述文件共用同一套探测
plugin_deps_ok() {
  local dep
  for dep in "$@"; do
    requires_spec_present "cmd:$dep" || return 1
  done
  return 0
}

# <插件目录>：跑 toggle requires，依赖写 _PLUGIN_TOGGLE_REQUIRES_OUT，返回它的退出码（124 = 超时）
# requires 输出里的 @status 是能力标记：剥离后置 _PLUGIN_TOGGLE_HAS_STATUS=1（表示支持 toggle status）
# 需要在进程替换里并行的调用方（toggle --list、plugin_validate）仍自己内联写
plugin_toggle_requires() {
  local rc=0 raw out="" tok
  _PLUGIN_TOGGLE_HAS_STATUS=0
  raw="$(timeout "$_PLUGIN_TOGGLE_TIMEOUT" "$1/toggle" requires < /dev/null 2> /dev/null)" || rc=$?
  for tok in $raw; do
    case "$tok" in
      @status) _PLUGIN_TOGGLE_HAS_STATUS=1 ;;
      *) out="${out:+$out }$tok" ;;
    esac
  done
  _PLUGIN_TOGGLE_REQUIRES_OUT="$out"
  return "$rc"
}

# <插件目录>：跑 toggle status 真实状态；输出 0|1 并返回 0，否则返回 1（调用方先确认 requires 声明了 @status）
plugin_toggle_status() {
  local out
  [ -x "$1/toggle" ] || return 1
  out="$(timeout "$_PLUGIN_TOGGLE_STATUS_TIMEOUT" "$1/toggle" status < /dev/null 2> /dev/null)" || return 1
  case "$out" in
    0 | 1)
      printf '%s\n' "$out"; return 0
      ;;
  esac
  return 1
}
