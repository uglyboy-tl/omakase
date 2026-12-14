#!/usr/bin/env bash
# config.sh - 配置读取：defaults/default.conf 提供默认值，~/.config/omakase/local.conf 覆盖

import core/args core/path

OMAKASE_CONF_DEFAULTS_FILE="${OMAKASE_CONF_DEFAULTS_FILE:-${OMAKASE_HOME:-}/defaults/default.conf}"
_config_dir="$(path.config_dir)"
OMAKASE_CONF_LOCAL_FILE="${OMAKASE_CONF_LOCAL_FILE:-$_config_dir/local.conf}"

# 加载标记
declare -g _CONFIG_LOADED=0

# 插件目录的唯一定义处（plugin.sh 直接用这两个值）
: "${OMAKASE_PLUGIN_REPO_DIR:=${OMAKASE_HOME:-}/plugins}"
: "${OMAKASE_PLUGIN_USER_DIR:=$_config_dir/plugins}"
unset _config_dir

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

omakase_conf() { # <key> [默认值]
  _config_ensure
  local value="${!1-}"
  [ -n "$value" ] || value="${2:-}"
  printf '%s' "$value"
}

omakase_conf_list() { # <key>：逗号分隔 → 一行一项
  local value item
  local -a parts=()
  value="$(omakase_conf "$1")"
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
  # shellcheck disable=SC2155 # nameref 拆两句会变成给目标赋值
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
