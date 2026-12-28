#!/usr/bin/env bash
# config/engine.sh - 配置读取/写回：defaults/default.conf 给默认值，local.conf 覆盖，插件 defaults 只当数据解析

import core/path config/plugins

# 路径同进程求值（输出变量）：模块级不 fork
path.config_dir OMAKASE_CONFIG_DIR

OMAKASE_CONF_DEFAULTS_FILE="${OMAKASE_CONF_DEFAULTS_FILE:-${OMAKASE_HOME:-}/defaults/default.conf}"
OMAKASE_CONF_LOCAL_FILE="${OMAKASE_CONF_LOCAL_FILE:-$OMAKASE_CONFIG_DIR/local.conf}"

declare -g _CONFIG_LOADED=0

# 插件目录统一由 core/path 解析；这里只补出环境变量供插件实现使用
config_plugin_repo_dir PLUGINS_REPO_DIR
OMAKASE_PLUGIN_REPO_DIR="$PLUGINS_REPO_DIR"
config_plugin_user_dir PLUGINS_USER_DIR
OMAKASE_PLUGIN_USER_DIR="$PLUGINS_USER_DIR"

# <repo数组名> <user数组名>：生成生效插件的 defaults 列表
# 仓库第一方默认参与，除非同 id 的用户覆盖已启用；用户只保留已启用插件的 defaults。
# shellcheck disable=SC2034  # 通过 nameref 写回调用方数组
_config_plugin_defaults_files() {
  local -n repo_ref="$1" user_ref="$2"
  local -a user_confs=("$OMAKASE_PLUGIN_USER_DIR"/*/plugin.conf)
  local -a enabled_order=()
  local -A enabled=() active_id=()
  local conf file dir id
  repo_ref=("$OMAKASE_PLUGIN_REPO_DIR"/*/defaults.conf)
  user_ref=()
  [ -e "${user_confs[0]:-}" ] || return 0
  config_plugin_enabled_conf conf
  config_plugin_enabled_load "$conf" enabled_order enabled
  [ "${#enabled[@]}" -gt 0 ] || return 0
  for file in "${user_confs[@]}"; do
    local -A fields=()
    config_plugin_conf_load "$file" fields id || continue
    [ -n "$id" ] && [ -n "${enabled[$id]:-}" ] || continue
    active_id["$id"]=1
    dir="${file%/plugin.conf}"
    [ -f "$dir/defaults.conf" ] && user_ref+=("$dir/defaults.conf")
  done
  local -a kept=()
  for file in "${repo_ref[@]}"; do
    [ -f "$file" ] || continue
    id="${file%/defaults.conf}"
    id="${id##*/}"
    [ -z "${active_id[$id]:-}" ] && kept+=("$file")
  done
  repo_ref=("${kept[@]}")
}

# 插件 defaults 不允许执行，只解析简单的 key=value（去除首尾空白与成对引号）
_config_load_plugin_defaults() { # <文件...>
  local file line key value
  for file in "$@"; do
    [ -f "$file" ] || continue
    while IFS= read -r line || [ -n "$line" ]; do
      case "$line" in '' | '#'*) continue ;; esac
      key="${line%%=*}"
      value="${line#*=}"
      key="${key//[[:space:]]/}"
      value="${value#"${value%%[![:space:]]*}"}"
      value="${value%"${value##*[![:space:]]}"}"
      [[ $key =~ ^[a-z][a-z0-9_]*$ ]] || continue
      case "$value" in
        \"*\")
          value="${value#\"}"
          value="${value%\"}"
          ;;
        \'*\')
          value="${value#\'}"
          value="${value%\'}"
          ;;
      esac
      printf -v "$key" '%s' "$value"
    done < "$file"
  done
  return 0
}

# 系统默认值与用户 local.conf 直接 source；插件配置只当数据解析，绝不执行
_config_load() {
  local had_u=0
  if [ -f "$OMAKASE_CONF_DEFAULTS_FILE" ]; then
    # shellcheck disable=SC1090  # 用 . 不走 import.sh 覆盖的 source（会按模块去重）
    . "$OMAKASE_CONF_DEFAULTS_FILE" || printf '配置有误：%s\n' "$OMAKASE_CONF_DEFAULTS_FILE" >&2
  fi
  local -a user_plugins=("$OMAKASE_PLUGIN_USER_DIR"/*/plugin.conf)
  if [ -e "${user_plugins[0]:-}" ]; then
    local -a repo_defaults=() user_defaults=()
    _config_plugin_defaults_files repo_defaults user_defaults
    _config_load_plugin_defaults "${repo_defaults[@]}" "${user_defaults[@]}"
  else
    _config_load_plugin_defaults "$OMAKASE_PLUGIN_REPO_DIR"/*/defaults.conf
  fi
  if [ -f "$OMAKASE_CONF_LOCAL_FILE" ]; then
    # local.conf 是用户手写：set -u 下引用未定义变量会让整个进程退出，先关掉再恢复
    [[ $- == *u* ]] && had_u=1
    set +u
    # shellcheck disable=SC1090
    . "$OMAKASE_CONF_LOCAL_FILE" || printf '配置有误：%s\n' "$OMAKASE_CONF_LOCAL_FILE" >&2
    [ "$had_u" = 1 ] && set -u
  fi
  return 0
}

# 进程内取值到变量 $1（不 fork；omakase_conf 是它的打印版）
omakase_conf_var() { # <变量> <key> [默认值]
  if [ "$_CONFIG_LOADED" != 1 ]; then
    _CONFIG_LOADED=1
    _config_load
  fi
  local _value="${!2-}"
  [ -n "$_value" ] || _value="${3:-}"
  printf -v "$1" '%s' "$_value"
}

omakase_conf() { # <key> [默认值]
  local _conf_out=""
  omakase_conf_var _conf_out "$1" "${2:-}"
  printf '%s' "$_conf_out"
}

omakase_conf_list() { # <key>：逗号分隔 → 一行一项
  local value="" item
  local -a parts=()
  omakase_conf_var value "$1"
  [ -n "$value" ] || return 0
  local IFS=','
  read -ra parts <<< "$value"
  for item in "${parts[@]}"; do
    item="${item#"${item%%[![:space:]]*}"}"
    item="${item%"${item##*[![:space:]]}"}"
    [ -n "$item" ] && printf '%s\n' "$item"
  done
}

_config_file_declares_key() { # <文件> <键>
  local file="$1" key="$2" line
  [ -r "$file" ] || return 1
  while IFS= read -r line || [ -n "$line" ]; do
    [[ $line =~ ^[[:space:]]*${key}= ]] && return 0
  done < "$file"
  return 1
}

# <键>：是否在 defaults/default.conf 或生效插件的 defaults.conf 里声明过
_config_key_declared() {
  local key="$1" file
  local -a repo_defaults=() user_defaults=() user_plugins=()
  _config_file_declares_key "$OMAKASE_CONF_DEFAULTS_FILE" "$key" && return 0
  user_plugins=("$OMAKASE_PLUGIN_USER_DIR"/*/plugin.conf)
  if [ -e "${user_plugins[0]:-}" ]; then
    _config_plugin_defaults_files repo_defaults user_defaults
  else
    repo_defaults=("$OMAKASE_PLUGIN_REPO_DIR"/*/defaults.conf)
  fi
  for file in "${repo_defaults[@]}" "${user_defaults[@]}"; do
    _config_file_declares_key "$file" "$key" && return 0
  done
  return 1
}

_config_require_known_key() { # <键>
  local key="${1:-}"
  [[ $key =~ ^[a-z][a-z0-9_]*$ ]] || {
    printf '配置键名不合法：%s\n' "$key" >&2
    return 1
  }
  _config_key_declared "$key" || {
    printf '未知配置键：%s（需在 defaults.conf 声明）\n' "$key" >&2
    return 1
  }
}

# <键>：取 defaults（含插件 defaults，不含 local.conf）里的默认值
_config_default_value() {
  local key="$1"
  (
    unset "$key"
    OMAKASE_CONF_LOCAL_FILE=""
    _config_load
    printf '%s' "${!key-}"
  )
}

# <键> <替换行；空 = 删除该键>
_config_rewrite_local() {
  local key="$1" replacement="${2:-}" file="$OMAKASE_CONF_LOCAL_FILE"
  local dir="${file%/*}" tmp line found=0 mode=644
  if [ -z "$replacement" ] && [ ! -f "$file" ]; then return 0; fi
  [ "$dir" = "$file" ] || mkdir -p "$dir" || return 1
  if [ -f "$file" ]; then
    mode="$(stat -c %a "$file" 2> /dev/null || printf 644)"
  fi
  tmp="$(mktemp "${file}.XXXXXX")" || return 1
  {
    if [ -f "$file" ]; then
      while IFS= read -r line || [ -n "$line" ]; do
        if [[ $line =~ ^[[:space:]]*${key}= ]]; then
          if [ -n "$replacement" ]; then printf '%s\n' "$replacement"; fi
          found=1
        else
          printf '%s\n' "$line"
        fi
      done < "$file"
    fi
    if [ "$found" = 0 ] && [ -n "$replacement" ]; then
      printf '%s\n' "$replacement"
    fi
  } > "$tmp" || {
    rm -f "$tmp"
    return 1
  }
  if [ -z "$replacement" ] && [ "$found" = 0 ]; then
    rm -f "$tmp"
    return 0
  fi
  chmod "$mode" "$tmp" 2> /dev/null || true
  mv -f "$tmp" "$file" || {
    rm -f "$tmp"
    return 1
  }
}

# <键> <值>：写 local.conf；值等于默认值时删除该键（恢复默认）
config_set() {
  local key="${1:-}" value="${2:-}" quoted="" default=""
  _config_require_known_key "$key" || return 1
  case "$value" in
    *$'\n'* | *$'\r'*)
      printf '配置值不能包含换行：%s\n' "$key" >&2
      return 1
      ;;
  esac
  default="$(_config_default_value "$key")"
  if [ "$value" = "$default" ]; then
    _config_rewrite_local "$key" ""
    return
  fi
  if [[ $value =~ ^[A-Za-z0-9_./:@,+%-]*$ ]]; then
    quoted="$value"
  else
    quoted="${value//\\/\\\\}"
    quoted="${quoted//\"/\\\"}"
    quoted="${quoted//\$/\\\$}"
    quoted="${quoted//\`/\\\`}"
    quoted="\"$quoted\""
  fi
  _config_rewrite_local "$key" "$key=$quoted"
}

# <键>：删除 local.conf 里的配置行，恢复默认值
config_reset() {
  local key="${1:-}"
  _config_require_known_key "$key" || return 1
  _config_rewrite_local "$key" ""
}
