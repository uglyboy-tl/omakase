#!/usr/bin/env bash
# config.sh - 配置读取：defaults/default.conf 提供默认值，~/.config/omakase/local.conf 覆盖

import core/args core/path

# 路径同进程求值（path.*_dir 把结果落到 SCRIPT_*_DIR）：模块级不 fork
path.config_dir > /dev/null

OMAKASE_CONF_DEFAULTS_FILE="${OMAKASE_CONF_DEFAULTS_FILE:-${OMAKASE_HOME:-}/defaults/default.conf}"
OMAKASE_CONF_LOCAL_FILE="${OMAKASE_CONF_LOCAL_FILE:-$SCRIPT_CONFIG_DIR/local.conf}"

# 加载标记
declare -g _CONFIG_LOADED=0

# 插件目录的唯一定义处（plugin.sh 直接用这两个值）
: "${OMAKASE_PLUGIN_REPO_DIR:=${OMAKASE_HOME:-}/plugins}"
: "${OMAKASE_PLUGIN_USER_DIR:=$SCRIPT_CONFIG_DIR/plugins}"

# 系统默认值与用户 local.conf 直接 source；插件配置（仓库 + 用户目录）只当数据解析，绝不执行
_config_load() {
  local file line key value
  if [ -f "$OMAKASE_CONF_DEFAULTS_FILE" ]; then
    # shellcheck disable=SC1090  # 用 . 不走 import.sh 覆盖的 source（会按模块去重）
    . "$OMAKASE_CONF_DEFAULTS_FILE" || printf '配置有误：%s\n' "$OMAKASE_CONF_DEFAULTS_FILE" >&2
  fi
  for file in "$OMAKASE_PLUGIN_REPO_DIR"/*/defaults.conf "$OMAKASE_PLUGIN_USER_DIR"/*/defaults.conf; do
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
  if [ -f "$OMAKASE_CONF_LOCAL_FILE" ]; then
    # local.conf 是用户手写：set -u 下引用未定义变量会让整个进程退出，先关掉再恢复
    local had_u=0
    [[ $- == *u* ]] && had_u=1
    set +u
    # shellcheck disable=SC1090
    . "$OMAKASE_CONF_LOCAL_FILE" || printf '配置有误：%s\n' "$OMAKASE_CONF_LOCAL_FILE" >&2
    [ "$had_u" = 1 ] && set -u
  fi
  return 0
}

_config_ensure() {
  [ "$_CONFIG_LOADED" = 1 ] && return 0
  _CONFIG_LOADED=1
  _config_load
}

# 进程内取值到变量 $1（不 fork；omakase_conf 是它的打印版）
omakase_conf_var() { # <变量> <key> [默认值]
  _config_ensure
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

config_cli() {
  args.init "读配置值：一行一个，与参数同序"
  args.add_options "ARG" "键" "配置键名，可给多个"
  args.add_options "EXAMPLE" "ui_font_family volume_step" "一次读多个键"
  args.process "$@"
  # shellcheck disable=SC2155
  declare -n pos=$(args.args)
  if [ "${#pos[@]}" -eq 0 ]; then
    args.show_help >&2
    return 1
  fi
  local key
  for key in "${pos[@]}"; do
    omakase_conf "$key"
    printf '\n'
  done
}
