#!/usr/bin/env bash
# plugin/info.sh - `omakase plugin info <id>`：字段 + 完整校验
#
# 单 id 查询：plugin_find 定位后一次解析 plugin.conf，不加载 config/scan。
# 校验项与 plugin_enable 用的 plugin_validate 保持一致。

import plugin/registry plugin/validate plugin/toggle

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

  local name desc bin requires depends aliases menu_label kinds="" problems modules
  plugin_field name
  name="$_PLUGIN_FIELD"
  plugin_field description
  desc="$_PLUGIN_FIELD"
  plugin_field bin
  bin="$_PLUGIN_FIELD"
  plugin_field requires
  requires="$_PLUGIN_FIELD"
  plugin_field depends
  depends="$_PLUGIN_FIELD"
  plugin_field alias
  aliases="$_PLUGIN_FIELD"
  plugin_field menu_label
  menu_label="$_PLUGIN_FIELD"

  [ -f "$_PLUGIN_DIR/polybar.ini" ] && kinds+="bar-widget "
  [ -s "$_PLUGIN_DIR/bindings.sxhkd" ] && kinds+="bindings "
  [ -x "$_PLUGIN_DIR/toggle" ] && kinds+="toggle "
  [ -n "$menu_label" ] && kinds+="menu "
  kinds="${kinds% }"

  plugin_state "$_PLUGIN_ID" "$_PLUGIN_FIRST_PARTY" "$requires" "$depends"

  printf 'id          %s\n' "$id"
  printf '名称        %s\n' "$name"
  printf '说明        %s\n' "$desc"
  printf '状态        %s\n' "$_PLUGIN_STATE"
  printf '槽位        %s\n' "$kinds"
  if [ -f "$_PLUGIN_DIR/polybar.ini" ]; then
    modules="$(grep -o '^\[module/[^]]*\]' "$_PLUGIN_DIR/polybar.ini" 2> /dev/null |
      sed 's/^\[module\///; s/\]$//' | tr '\n' ' ' || true)"
    [ -n "$modules" ] && printf 'bar 模块    %s\n' "${modules% }"
  fi
  [ -n "$bin" ] && printf '实现        %s\n' "$bin"
  [ -n "$requires" ] && printf '依赖        %s\n' "$requires"
  [ -n "$depends" ] && printf '插件依赖    %s\n' "$depends"
  if [ -x "$_PLUGIN_DIR/toggle" ]; then
    plugin_toggle_requires "$_PLUGIN_DIR" || true
    [ -n "$_PLUGIN_TOGGLE_REQUIRES_OUT" ] && printf '开关依赖    %s\n' "$_PLUGIN_TOGGLE_REQUIRES_OUT"
    [ "$_PLUGIN_TOGGLE_HAS_STATUS" = 1 ] && printf '真实状态    支持\n'
  fi
  [ -n "$aliases" ] && printf '别名        %s\n' "$aliases"
  printf '目录        %s\n' "$_PLUGIN_DIR"

  if problems="$(plugin_validate "$id")"; then
    printf '校验        通过\n'
  else
    printf '校验        有问题\n'
    printf '%s\n' "$problems" | sed 's/^/            /'
  fi
}
