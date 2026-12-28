#!/usr/bin/env bash
# plugin/registry.sh - 插件目录 / 字段 / 启停状态：插件发现与身份的唯一来源

# 路径走 core/path，同进程求值（不 fork，输出变量回传）
import core/path config/plugins plugin/deps

path.config_dir _PLUGIN_CONFIG_DIR
path.state_dir _PLUGIN_STATE_ROOT
config_plugin_repo_dir _PLUGIN_REPO_DIR
config_plugin_user_dir _PLUGIN_USER_DIR
config_plugin_enabled_conf _PLUGIN_ENABLED_CONF
_PLUGIN_STATE_DIR="${PLUGIN_TOGGLE_DIR:-$_PLUGIN_STATE_ROOT/plugins}"
_PLUGIN_OUT_POLYBAR="${PLUGINS_POLYBAR_OUT:-$_PLUGIN_CONFIG_DIR/polybar/plugins.ini}"
_PLUGIN_OUT_SXHKD="${PLUGINS_SXHKD_OUT:-$_PLUGIN_CONFIG_DIR/hooks/plugins.sxhkd}"
declare -g _PLUGIN_DIR="" _PLUGIN_CONF="" _PLUGIN_FIRST_PARTY=0 _PLUGIN_ID="" _PLUGIN_ID_RAW=""
declare -g _PLUGIN_FIELD="" _PLUGIN_STATE=""
declare -ga _PLUGIN_ENABLED_CACHE=()
declare -gA _PLUGIN_ENABLED_SET=()
declare -g _PLUGIN_ENABLED_CACHE_LOADED=0
declare -gA _PLUGIN_FIELDS=()
declare -gA _PLUGIN_META_LOADED=()
declare -gA _PLUGIN_META_REQUIRES=()
declare -gA _PLUGIN_META_DEPENDS=()
declare -gA _PLUGIN_AVAIL=()
declare -g _PLUGIN_DEPENDS_MISSING=""

# 读 plugin.conf 到行/字段缓存（不校验 id）
_plugin_lines_load() { # <plugin.conf>
  config_plugin_conf_load "$1" _PLUGIN_FIELDS _PLUGIN_ID_RAW
}

# 读 plugin.conf 的 id/requires/depends 到调用方局部 m_*（不碰全局字段缓存）
# shellcheck disable=SC2034  # 结果变量由调用方读取
_plugin_meta_parse_file() { # <conf>
  m_id=""
  m_requires=""
  m_depends=""
  local -A fields=()
  config_plugin_conf_load "$1" fields m_id || return 1
  m_requires="${fields[requires]-}"
  m_depends="${fields[depends]-}"
}

# 按 id 懒加载 plugin.conf 的 requires/depends；默认取生效版本（未启用的用户覆盖回落第一方），raw=1 取用户优先原始版本
_plugin_meta_load() { # <id> [raw]
  local id="$1" raw="${2:-0}"
  local m_id m_requires m_depends
  local u_dir="" u_req="" u_dep=""
  local r_req="" r_dep="" have_repo=0
  if [ "$raw" != 1 ] && [ -n "${_PLUGIN_META_LOADED[$id]+x}" ]; then
    [ "${_PLUGIN_META_LOADED[$id]}" = 1 ]
    return
  fi
  case "$id" in
    "" | *[!A-Za-z0-9._-]* | [!A-Za-z0-9]*) return 1 ;;
  esac
  if _plugin_meta_parse_file "$_PLUGIN_USER_DIR/$id/plugin.conf" && [ "$m_id" = "$id" ]; then
    u_dir="$_PLUGIN_USER_DIR/$id"
    u_req="$m_requires"
    u_dep="$m_depends"
  else
    local candidate
    for candidate in "$_PLUGIN_USER_DIR"/*/; do
      _plugin_meta_parse_file "${candidate}plugin.conf" || continue
      [ "$m_id" = "$id" ] || continue
      u_dir="${candidate%/}"
      u_req="$m_requires"
      u_dep="$m_depends"
      break
    done
  fi
  if _plugin_meta_parse_file "$_PLUGIN_REPO_DIR/$id/plugin.conf" && [ "$m_id" = "$id" ]; then
    have_repo=1
    r_req="$m_requires"
    r_dep="$m_depends"
  fi

  local use_user=0
  if [ -n "$u_dir" ] && { [ "$raw" = 1 ] || [ "$have_repo" = 0 ] || plugin_enabled "$id"; }; then
    use_user=1
  fi
  if [ "$use_user" = 1 ] || [ "$have_repo" = 1 ]; then
    if [ "$use_user" = 1 ]; then
      m_requires="$u_req"
      m_depends="$u_dep"
    else
      m_requires="$r_req"
      m_depends="$r_dep"
    fi
    _PLUGIN_META_REQUIRES["$id"]="$m_requires"
    _PLUGIN_META_DEPENDS["$id"]="$m_depends"
    if [ "$raw" = 1 ]; then unset '_PLUGIN_META_LOADED[$id]'; else _PLUGIN_META_LOADED["$id"]=1; fi
    return 0
  fi
  _PLUGIN_META_REQUIRES["$id"]=""
  _PLUGIN_META_DEPENDS["$id"]=""
  if [ "$raw" = 1 ]; then unset '_PLUGIN_META_LOADED[$id]'; else _PLUGIN_META_LOADED["$id"]=0; fi
  return 1
}

# <key>：从字段缓存取值写进 _PLUGIN_FIELD；没有则为空
# 同名行后者覆盖（配置不该重复写，这里只是容错）
plugin_field() {
  _PLUGIN_FIELD="${_PLUGIN_FIELDS[$1]-}"
}

# 取解析阶段记录的首个 id（设置 _PLUGIN_ID）；没有返回 1
# 与 plugin_field 的区别：id 首次出现就定（后面再写也不改身份）
_plugin_parse_id() {
  _PLUGIN_ID="$_PLUGIN_ID_RAW"
  [ -n "$_PLUGIN_ID" ]
}

# <id>：设置 _PLUGIN_DIR / _PLUGIN_CONF / _PLUGIN_FIRST_PARTY / _PLUGIN_FIELDS（原始定位：用户覆盖优先）
plugin_find_raw() {
  local id="$1" dir
  _PLUGIN_DIR=""
  _PLUGIN_CONF=""
  _PLUGIN_ID=""
  _PLUGIN_ID_RAW=""
  _PLUGIN_FIRST_PARTY=0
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

# <id>：定位当前生效插件；用户覆盖第一方但未启用时回落到仓库第一方
plugin_find() {
  local id="$1" user_dir user_conf
  plugin_find_raw "$id" || return 1
  if [ "$_PLUGIN_FIRST_PARTY" = 0 ] && plugin_bundled "$id" && ! plugin_enabled "$id"; then
    user_dir="$_PLUGIN_DIR"
    user_conf="$_PLUGIN_CONF"
    _PLUGIN_DIR="$_PLUGIN_REPO_DIR/$id"
    _PLUGIN_CONF="$_PLUGIN_REPO_DIR/$id/plugin.conf"
    _PLUGIN_FIRST_PARTY=1
    _PLUGIN_FIELDS=()
    if ! { _plugin_lines_load "$_PLUGIN_CONF" && _plugin_parse_id && [ "$_PLUGIN_ID" = "$id" ]; }; then
      _PLUGIN_DIR="$user_dir"
      _PLUGIN_CONF="$user_conf"
      _PLUGIN_FIRST_PARTY=0
      _plugin_lines_load "$user_conf" || true
      _plugin_parse_id || {
        _PLUGIN_ID="$id"
        _PLUGIN_ID_RAW="$id"
      }
    fi
  fi
}

# 扫描仓库 + 用户插件目录：内置在前（目录顺序），同 id 用户版覆盖内置并在原位，其余用户插件按 enabled 顺序再按目录名。
# 每行 id<TAB>dir<TAB>first_party<TAB>alias<TAB>requires<TAB>depends<TAB>bin<TAB>name<TAB>menu_label<TAB>user_shadow（空为 -）；坏目录跳过。
_plugin_scan_rows() { # <alias过滤，空=不过滤>
  local filter="$1"
  local -a user=("$_PLUGIN_USER_DIR"/*/plugin.conf) repo=("$_PLUGIN_REPO_DIR"/*/plugin.conf)
  [ -e "${user[0]:-}" ] || user=()
  [ -e "${repo[0]:-}" ] || repo=()
  [ "${#user[@]}" -gt 0 ] || [ "${#repo[@]}" -gt 0 ] || return 0
  plugin_enabled_load
  awk -v uc="${#user[@]}" -v enabled_list="${_PLUGIN_ENABLED_CACHE[*]}" -v filter="$filter" '
    BEGIN {
      for (i = 1; i < ARGC; i++) user_path[ARGV[i]] = (i <= uc)
      n = split(enabled_list, ids, " ")
      for (j = 1; j <= n; j++) {
        if (ids[j] == "") continue
        enabled[ids[j]] = 1
        enabled_order[++enabled_n] = ids[j]
      }
    }
    function match_alias(s,   a, n, i) {
      n = split(s, a, /[ \t]+/)
      for (i = 1; i <= n; i++) if (a[i] == filter) return 1
      return 0
    }
    function row(id, dir, fp, a, r, d, b, n, m, sh) {
      if (filter != "" && !match_alias(a)) return
      print id "\t" dir "\t" fp "\t" (a == "" ? "-" : a) "\t" (r == "" ? "-" : r) "\t" (d == "" ? "-" : d) "\t" (b == "" ? "-" : b) "\t" (n == "" ? "-" : n) "\t" (m == "" ? "-" : m) "\t" (sh == "" ? "-" : sh)
    }
    function emit_user(id,   u) {
      split(user[id], u, SUBSEP)
      row(id, u[1], 0, u[2], u[3], u[4], u[5], u[6], u[7], "")
    }
    function flush(   u) {
      if (!have) return
      have = 0
      if (id !~ /^[A-Za-z0-9][A-Za-z0-9._-]*$/) return
      if (is_user) {
        if (id in user) return
        user[id] = dir SUBSEP alias SUBSEP req SUBSEP dep SUBSEP bin SUBSEP name SUBSEP menu
        user_order[++user_n] = id
        return
      }
      if (id in emitted) return
      if (id in user) {
        emitted[id] = 1
        if (id in enabled) {
          split(user[id], u, SUBSEP)
          row(id, u[1], 0, u[2], u[3], u[4], u[5], u[6], u[7], "")
        } else {
          row(id, dir, 1, alias, req, dep, bin, name, menu, 1)
        }
        return
      }
      emitted[id] = 1
      row(id, dir, 1, alias, req, dep, bin, name, menu, "")
    }
    FNR == 1 {
      flush()
      have = 1; is_user = user_path[FILENAME]
      dir = FILENAME; sub(/\/plugin.conf$/, "", dir)
      id = ""; bin = ""; alias = ""; req = ""; dep = ""; name = ""; menu = ""; seen = 0
    }
    {
      if ($0 ~ /^[!=]/) next
      i = index($0, "="); if (!i) next
      k = substr($0, 1, i - 1); v = substr($0, i + 1)
      if (k == "id") { if (!seen) { id = v; seen = 1 } }
      else if (k == "name") name = v
      else if (k == "bin") bin = v
      else if (k == "alias") alias = v
      else if (k == "requires") req = v
      else if (k == "depends") dep = v
      else if (k == "menu_label") menu = v
    }
    END {
      flush()
      if (user_n == 0) exit
      for (i = 1; i <= enabled_n; i++) {
        id = enabled_order[i]
        if (!(id in user) || (id in emitted)) continue
        emitted[id] = 1
        emit_user(id)
      }
      for (i = 1; i <= user_n; i++) {
        id = user_order[i]
        if (id in emitted) continue
        emit_user(id)
      }
    }
  ' "${user[@]}" "${repo[@]}"
}

plugin_scan_dirs() { _plugin_scan_rows ""; }

# <alias>：只输出声明该 alias 的候选行（顺序/覆盖/字段规则同 plugin_scan_dirs）
plugin_alias_scan() { _plugin_scan_rows "$1"; }

# 启用列表读入缓存：scan / 查询 / doctor 共用，不能每次重读 plugins.conf
plugin_enabled_load() {
  [ "$_PLUGIN_ENABLED_CACHE_LOADED" = 1 ] && return 0
  _PLUGIN_ENABLED_CACHE_LOADED=1
  config_plugin_enabled_load "$_PLUGIN_ENABLED_CONF" _PLUGIN_ENABLED_CACHE _PLUGIN_ENABLED_SET
}

# <id>：第三方是否在启用列表里
plugin_enabled() {
  plugin_enabled_load
  [ -n "${_PLUGIN_ENABLED_SET[$1]:-}" ]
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
  config_plugin_enabled_load "$_PLUGIN_ENABLED_CONF" _PLUGIN_ENABLED_CACHE _PLUGIN_ENABLED_SET
  _PLUGIN_ENABLED_CACHE_LOADED=1
  _PLUGIN_AVAIL=()
  _PLUGIN_META_LOADED=()
  _PLUGIN_META_REQUIRES=()
  _PLUGIN_META_DEPENDS=()
}

# <id>：仓库里有没有这个 id
plugin_bundled() {
  [ -f "$_PLUGIN_REPO_DIR/$1/plugin.conf" ]
}

# <id> <first_party>：当前生效插件是否来自仓库第一方（用户覆盖启用后算第三方）
plugin_is_first_party() {
  [ "$2" = 1 ]
}

# <id>：插件是否可用（存在 + 活跃 + requires 满足 + depends 递归可用）；结果按 id 缓存
plugin_available() {
  local id="$1" dep saved_missing
  case "${_PLUGIN_AVAIL[$id]:-}" in
    ok) return 0 ;;
    bad | visiting) return 1 ;;
  esac
  if ! _plugin_meta_load "$id"; then
    _PLUGIN_AVAIL["$id"]=bad
    return 1
  fi
  saved_missing="$_PLUGIN_MISSING"
  local req="${_PLUGIN_META_REQUIRES[$id]-}"
  if [ -n "$req" ] && ! plugin_deps_missing "$req"; then
    _PLUGIN_MISSING="$saved_missing"
    _PLUGIN_AVAIL["$id"]=bad
    return 1
  fi
  if ! plugin_bundled "$id" && ! plugin_enabled "$id"; then
    _PLUGIN_MISSING="$saved_missing"
    _PLUGIN_AVAIL["$id"]=bad
    return 1
  fi
  _PLUGIN_AVAIL["$id"]=visiting
  local deps_text="${_PLUGIN_META_DEPENDS[$id]-}"
  if [ -n "$deps_text" ]; then
    local -a deps=()
    read -r -a deps <<< "$deps_text"
    for dep in "${deps[@]}"; do
      if ! plugin_available "$dep"; then
        _PLUGIN_MISSING="$saved_missing"
        _PLUGIN_AVAIL["$id"]=bad
        return 1
      fi
    done
  fi
  _PLUGIN_MISSING="$saved_missing"
  _PLUGIN_AVAIL["$id"]=ok
  return 0
}

# <depends字符串>：缺失/不可用的前置插件写进 _PLUGIN_DEPENDS_MISSING，返回 0=齐全
plugin_depends_missing() {
  local dep
  _PLUGIN_DEPENDS_MISSING=""
  [ -n "$1" ] || return 0
  local -a deps=()
  read -r -a deps <<< "$1"
  for dep in "${deps[@]}"; do
    if ! plugin_available "$dep"; then
      _PLUGIN_DEPENDS_MISSING="${_PLUGIN_DEPENDS_MISSING:+$_PLUGIN_DEPENDS_MISSING }$dep"
    fi
  done
  [ -z "$_PLUGIN_DEPENDS_MISSING" ]
}

# <requires> <depends>：扫描行里的依赖字段（空为 -）齐全；缺的写进 _PLUGIN_*_MISSING
plugin_deps_fields_ok() {
  case "$1" in "" | -) ;; *) plugin_deps_missing "$1" || return 1 ;; esac
  case "$2" in "" | -) ;; *) plugin_depends_missing "$2" || return 1 ;; esac
  return 0
}

# <id> <first_party> <requires> <depends>：bundled / enabled / disabled / blocked（缺 requires 或插件依赖）
plugin_state() {
  local id="$1" fp="$2" req="$3" dep="$4"
  _PLUGIN_MISSING=""
  if ! plugin_deps_fields_ok "$req" "$dep"; then
    _PLUGIN_STATE="blocked"
    return 0
  fi
  if plugin_is_first_party "$id" "$fp"; then
    _PLUGIN_STATE="bundled"
  elif plugin_enabled "$id"; then
    _PLUGIN_STATE="enabled"
  else
    _PLUGIN_STATE="disabled"
  fi
}

# 输出 id<TAB>dir：第一方 + 已启用的第三方（装配产物与键位的作用范围）
# 同时填充 PLUGIN_ACTIVE_DIRS，同进程取值可写 `plugin_active_dirs > /dev/null` 后读数组
declare -ga PLUGIN_ACTIVE_DIRS=() PLUGIN_ACTIVE_NAMES=()
plugin_active_dirs() {
  PLUGIN_ACTIVE_DIRS=()
  PLUGIN_ACTIVE_NAMES=()
  local id dir fp name requires depends static_dir
  while IFS=$'\t' read -r id dir fp _ requires depends _ name _ _; do
    plugin_is_first_party "$id" "$fp" || plugin_enabled "$id" || continue
    plugin_deps_fields_ok "$requires" "$depends" || continue
    [ "$name" = "-" ] && name=""
    # 第一方静态装配保留；用户覆盖按自己的实现另给一套静态内容
    if [ "$fp" = 0 ] && plugin_bundled "$id"; then
      static_dir="$_PLUGIN_REPO_DIR/$id"
      PLUGIN_ACTIVE_DIRS+=("$static_dir")
      PLUGIN_ACTIVE_NAMES+=("$name")
      printf '%s\t%s\n' "$id" "$static_dir"
    fi
    PLUGIN_ACTIVE_DIRS+=("$dir")
    PLUGIN_ACTIVE_NAMES+=("$name")
    printf '%s\t%s\n' "$id" "$dir"
  done < <(plugin_scan_dirs)
}

# 输出 id<TAB>dir：已启用的第三方（合并进 polybar/sxhkd 生成物的范围；第一方走静态装配）
plugin_merged_dirs() {
  local id dir fp requires depends
  while IFS=$'\t' read -r id dir fp _ requires depends _ _ _; do
    plugin_is_first_party "$id" "$fp" && continue
    plugin_enabled "$id" || continue
    plugin_deps_fields_ok "$requires" "$depends" || continue
    printf '%s\t%s\n' "$id" "$dir"
  done < <(plugin_scan_dirs)
}

# <id> [first_party]：第三方必须已启用，否则报到 stderr 并返回 1
plugin_require_enabled() {
  local id="$1" fp="${2:-${_PLUGIN_FIRST_PARTY:-0}}"
  plugin_is_first_party "$id" "$fp" && return 0
  plugin_enabled "$id" && return 0
  printf '%s 插件未启用（omakase plugin enable %s）\n' "$id" "$id" >&2
  return 1
}
