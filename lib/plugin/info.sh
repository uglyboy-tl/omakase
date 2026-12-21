#!/usr/bin/env bash
# plugin/info.sh - `omakase plugin info <id>`：字段 + 完整校验
#
# 单 id 查询：plugin_find 定位后一次解析 plugin.conf，不加载 config/scan。
# 校验项与 plugin_enable 用的 plugin_validate 保持一致。

import plugin/registry plugin/deps plugin/validate

declare -g _INFO_NAME="" _INFO_DESC="" _INFO_BIN="" _INFO_REQUIRES="" _INFO_ALIAS=""
declare -g _INFO_MENU_LABEL="" _INFO_KINDS=""

_info_fields() {
  plugin_field name
  _INFO_NAME="$_PLUGIN_FIELD"
  plugin_field description
  _INFO_DESC="$_PLUGIN_FIELD"
  plugin_field bin
  _INFO_BIN="$_PLUGIN_FIELD"
  plugin_field requires
  _INFO_REQUIRES="$_PLUGIN_FIELD"
  plugin_field alias
  _INFO_ALIAS="$_PLUGIN_FIELD"
  plugin_field menu_label
  _INFO_MENU_LABEL="$_PLUGIN_FIELD"
}

# 槽位：bar-widget / bindings / toggle / menu
_info_kinds() {
  local kinds=""
  [ -f "$_PLUGIN_DIR/polybar.ini" ] && kinds+="bar-widget "
  [ -s "$_PLUGIN_DIR/bindings.sxhkd" ] && kinds+="bindings "
  [ -x "$_PLUGIN_DIR/toggle" ] && kinds+="toggle "
  [ -n "$_INFO_MENU_LABEL" ] && kinds+="menu "
  _INFO_KINDS="${kinds% }"
}

plugin_info_cli() {
  args.init "展开一个插件的字段"
  args.add_options "ARG" "id" "插件 id"
  args.process "$@"
  local _args_name
  args.args _args_name
  declare -n pos="$_args_name"
  local id="${pos[0]:-}"
  if ! plugin_find "$id"; then
    printf '未知插件：%s\n' "${id:-<空>}" >&2
    return 1
  fi

  _info_fields
  plugin_state "$_PLUGIN_ID" "$_PLUGIN_FIRST_PARTY"
  _info_kinds

  printf 'id          %s\n' "$id"
  printf '名称        %s\n' "$_INFO_NAME"
  printf '说明        %s\n' "$_INFO_DESC"
  printf '状态        %s\n' "$_PLUGIN_STATE"
  printf '槽位        %s\n' "$_INFO_KINDS"
  if [ -f "$_PLUGIN_DIR/polybar.ini" ]; then
    local modules
    modules="$(grep -o '^\[module/[^]]*\]' "$_PLUGIN_DIR/polybar.ini" 2> /dev/null |
      sed 's/^\[module\///; s/\]$//' | tr '\n' ' ' || true)"
    [ -n "$modules" ] && printf 'bar 模块    %s\n' "${modules% }"
  fi
  [ -n "$_INFO_BIN" ] && printf '实现        %s\n' "$_INFO_BIN"
  [ -n "$_INFO_REQUIRES" ] && printf '依赖        %s\n' "$_INFO_REQUIRES"
  if [ -x "$_PLUGIN_DIR/toggle" ]; then
    plugin_toggle_requires "$_PLUGIN_DIR" || true
    [ -n "$_PLUGIN_TOGGLE_REQUIRES_OUT" ] && printf '开关依赖    %s\n' "$_PLUGIN_TOGGLE_REQUIRES_OUT"
    [ "$_PLUGIN_TOGGLE_HAS_STATUS" = 1 ] && printf '真实状态    支持\n'
  fi
  [ -n "$_INFO_ALIAS" ] && printf '别名        %s\n' "$_INFO_ALIAS"
  printf '目录        %s\n' "$_PLUGIN_DIR"

  local problems
  if problems="$(plugin_validate "$id")"; then
    printf '校验        通过\n'
  else
    printf '校验        有问题\n'
    printf '%s\n' "$problems" | sed 's/^/            /'
  fi
}
