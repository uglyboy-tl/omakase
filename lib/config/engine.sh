#!/usr/bin/env bash
# config/engine.sh - 配置读取/写回：defaults/default.conf 给默认值，local.conf 覆盖，插件 defaults 只当数据解析

import core/path

# 路径同进程求值（输出变量）：模块级不 fork
path.config_dir OMAKASE_CONFIG_DIR

OMAKASE_CONF_DEFAULTS_FILE="${OMAKASE_CONF_DEFAULTS_FILE:-${OMAKASE_HOME:-}/defaults/default.conf}"
OMAKASE_CONF_LOCAL_FILE="${OMAKASE_CONF_LOCAL_FILE:-$OMAKASE_CONFIG_DIR/local.conf}"

declare -g _CONFIG_LOADED=0

# 插件目录的唯一定义处（插件入口直接用这两个值；PLUGINS_* 优先于 OMAKASE_PLUGIN_*）
: "${PLUGINS_REPO_DIR:=${OMAKASE_PLUGIN_REPO_DIR:-${OMAKASE_HOME:-}/plugins}}"
OMAKASE_PLUGIN_REPO_DIR="$PLUGINS_REPO_DIR"
: "${PLUGINS_USER_DIR:=${OMAKASE_PLUGIN_USER_DIR:-$OMAKASE_CONFIG_DIR/plugins}}"
OMAKASE_PLUGIN_USER_DIR="$PLUGINS_USER_DIR"

# 插件 defaults 不允许执行，只解析简单的 key=value（去除首尾空白与成对引号）
_config_load_plugin_defaults() { # <文件...>
  local file line key value
  for file in "$@"; do
    [ -f "$file" ] || continue
    while IFS= read -r line; do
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
  _config_load_plugin_defaults "$OMAKASE_PLUGIN_REPO_DIR"/*/defaults.conf "$OMAKASE_PLUGIN_USER_DIR"/*/defaults.conf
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

# <键>：是否在 defaults/default.conf 或任一插件 defaults.conf 里声明过
_config_key_declared() {
  local key="$1" file line
  for file in "$OMAKASE_CONF_DEFAULTS_FILE" "$OMAKASE_PLUGIN_REPO_DIR"/*/defaults.conf "$OMAKASE_PLUGIN_USER_DIR"/*/defaults.conf; do
    [ -r "$file" ] || continue
    while IFS= read -r line; do
      [[ $line =~ ^[[:space:]]*${key}= ]] && return 0
    done < "$file"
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
