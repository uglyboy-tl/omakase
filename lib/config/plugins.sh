#!/usr/bin/env bash
# config/plugins.sh - 插件目录、启用列表与 plugin.conf 解析的唯一共享入口

import core/path core/output

config_plugin_repo_dir() {
  local dir="${PLUGINS_REPO_DIR:-${OMAKASE_PLUGIN_REPO_DIR:-${OMAKASE_HOME:-}/plugins}}"
  output.write "${1:-}" "$dir" '%s\n'
}

config_plugin_user_dir() {
  local cfg dir
  path.config_dir cfg
  dir="${PLUGINS_USER_DIR:-${OMAKASE_PLUGIN_USER_DIR:-$cfg/plugins}}"
  output.write "${1:-}" "$dir" '%s\n'
}

config_plugin_enabled_conf() {
  local dir
  path.config_dir dir
  output.write "${1:-}" "${PLUGINS_CONF:-$dir/plugins.conf}" '%s\n'
}

# <conf> <顺序数组名> <集合表名>：读第一个 enabled= 行；后两者由调用方提供
# shellcheck disable=SC2034  # 通过 nameref 写回调用方数组
config_plugin_enabled_load() {
  local conf="$1" line id
  local -n order_ref="$2" set_ref="$3"
  order_ref=()
  set_ref=()
  [ -r "$conf" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      enabled=*)
        read -r -a order_ref <<< "${line#enabled=}"
        break
        ;;
    esac
  done < "$conf"
  for id in "${order_ref[@]}"; do
    set_ref["$id"]=1
  done
}

# <conf> <字段表名> <首 id 输出变量名>：plugin.conf 的唯一字段解析入口
# 空行、注释、! / = 开头行跳过；字段同名后者覆盖，首 id 取第一次出现
# shellcheck disable=SC2034  # 通过 nameref 写回调用方字段表/标量
config_plugin_conf_load() {
  [ -r "$1" ] || return 1
  local conf="$1"
  local -n fields_ref="$2" id_ref="$3"
  local key value id_seen=0 IFS='='
  fields_ref=()
  id_ref=""
  while read -r key value || [ -n "$key" ]; do
    case "$key" in
      '' | '#'* | '!'* | '='*) continue ;;
    esac
    if [ "$id_seen" = 0 ] && [ "$key" = id ]; then
      id_ref="$value"
      id_seen=1
    fi
    fields_ref["$key"]="$value"
  done < "$conf"
  return 0
}
