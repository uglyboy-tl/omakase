#!/usr/bin/env bash
# plugin/state.sh - 状态与启停：启用列表、状态推导、校验、enable/disable

import core/array
import plugin/scan

# plugins.conf 的 enabled= 只读一次：list / info / render 会反复问
_PLUGIN_ENABLED_READ=0
declare -ga _PLUGIN_ENABLED_IDS=()

_plugin_enabled_load() {
  [ "$_PLUGIN_ENABLED_READ" = 1 ] && return 0
  _PLUGIN_ENABLED_READ=1
  local line
  _PLUGIN_ENABLED_IDS=()
  [ -f "$PLUGINS_CONF" ] || return 0
  while IFS= read -r line; do
    case "$line" in '' | '#'*) continue ;; esac
    case "$line" in
      enabled=*)
        read -r -a _PLUGIN_ENABLED_IDS <<< "${line#enabled=}"
        return 0
        ;;
    esac
  done < "$PLUGINS_CONF"
}

plugin_enabled_value() {
  _plugin_enabled_load
  [ "${#_PLUGIN_ENABLED_IDS[@]}" -gt 0 ] && printf '%s' "${_PLUGIN_ENABLED_IDS[*]}"
}

plugin_enabled() {
  _plugin_enabled_load
  array.contains _PLUGIN_ENABLED_IDS "$1"
}

# 需要拼进生成物的只有第三方：第一方的装配是静态的（modules.ini / conf.d 直接引用）
plugin_merged_ids() {
  local id
  while IFS= read -r id; do
    plugin_first_party "$id" && continue
    plugin_enabled "$id" && printf '%s\n' "$id"
  done < <(plugin_ids)
}

plugin_state() {
  local id="$1"
  plugin_dir "$id" > /dev/null || {
    printf 'unknown'
    return 0
  }
  if [ -n "$(plugin_missing_deps "$id")" ]; then
    printf 'blocked'
  elif plugin_first_party "$id"; then
    printf 'bundled'
  elif plugin_enabled "$id"; then
    printf 'enabled'
  else
    printf 'disabled'
  fi
}

# 每个参数一个 id，不靠分词
plugin_write_enabled() {
  local ids="" tmp id
  for id in "$@"; do
    [ -n "$id" ] && ids="${ids:+$ids }$id"
  done
  mkdir -p "$(dirname "$PLUGINS_CONF")" || return 1
  tmp="$(mktemp "$PLUGINS_CONF.XXXXXX")" || return 1
  {
    printf '# omakase 插件启用列表（omakase plugin enable/disable 维护）\n'
    printf 'enabled=%s\n' "$ids"
  } > "$tmp" || {
    rm -f "$tmp"
    return 1
  }
  mv -f "$tmp" "$PLUGINS_CONF" || return 1
  read -r -a _PLUGIN_ENABLED_IDS <<< "$ids"
  _PLUGIN_ENABLED_READ=1
}

# 校验只检查「目录本身是否自洽」；缺依赖不算非法，只是不可用（见 plugin_state）
plugin_validate() { # <id>：问题一行一条写到 stdout
  local id="$1" dir kind bin link problems=""
  if ! dir="$(plugin_dir "$id")"; then
    printf '找不到插件目录：%s\n' "$id"
    return 1
  fi
  case "$id" in
    omakase*) problems="${problems}id 不能占用保留前缀 omakase：$id"$'\n' ;;
  esac
  plugin_id_valid "$id" ||
    problems="${problems}id 只能用字母数字与 . _ -（且不以符号开头）：$id"$'\n'

  for kind in id name; do
    [ -n "$(plugin_field "$1" "$kind")" ] || problems="${problems}缺少必填字段 $kind"$'\n'
  done

  if [ -x "$dir/toggle" ]; then
    "$dir/toggle" requires < /dev/null > /dev/null 2>&1 ||
      problems="${problems}toggle requires 返回非 0"$'\n'
  elif [ -f "$dir/toggle" ]; then
    problems="${problems}toggle 不可执行"$'\n'
  fi

  if plugin_kinds_has "$id" bar-widget; then
    grep -q '^\[module/' "$dir/polybar.ini" ||
      problems="${problems}polybar.ini 里没有任何 [module/...] 段落"$'\n'
  fi

  # defaults.conf 是可选的，但写了就必须是 key=value：笔误静默失效比报错难查
  if [ -f "$dir/defaults.conf" ]; then
    local badline
    badline="$(grep -vE '^[[:space:]]*(#|$)' "$dir/defaults.conf" | grep -vE '^[^=]+=' | head -n1)"
    [ -z "$badline" ] ||
      problems="${problems}defaults.conf 里这一行不是 key=value：$badline"$'\n'
  fi

  bin="$(plugin_field "$id" bin)"
  if [ -n "$bin" ]; then
    if ! plugin_bin_inside_dir "$bin"; then
      problems="${problems}bin 只能是插件目录内的文件名"$'\n'
    elif [ ! -x "$dir/$bin" ]; then
      problems="${problems}bin 不可执行：$bin"$'\n'
    fi
  fi

  link="$(find "$dir" -name .git -prune -o -type l -print -quit 2> /dev/null)"
  [ -z "$link" ] || problems="${problems}插件目录里不允许出现符号链接：$link"$'\n'

  [ -z "$problems" ] || {
    printf '%s' "$problems"
    return 1
  }
}

plugin_enable() {
  local id="$1" problems missing
  # 命令替换会吃掉末尾换行，补一个
  if ! problems="$(plugin_validate "$id")"; then
    printf '%s\n' "$problems" >&2
    return 1
  fi
  if plugin_first_party "$id"; then
    printf '第一方插件随仓库分发，不单独启用/停用；不想用就把它的键位和 bar 模块从你自己的配置里去掉\n' >&2
    return 1
  fi
  missing="$(plugin_missing_deps "$id")"
  if [ -n "$missing" ]; then
    printf '缺依赖：%s\n' "$missing" >&2
    return 1
  fi
  _plugin_enabled_load
  array.contains _PLUGIN_ENABLED_IDS "$id" || _PLUGIN_ENABLED_IDS+=("$id")
  plugin_write_enabled ${_PLUGIN_ENABLED_IDS[@]+"${_PLUGIN_ENABLED_IDS[@]}"} || return 1
  plugin_render || return 1
  plugin_reload
}

plugin_disable() {
  local id="$1" one
  local -a kept=()
  if plugin_first_party "$id"; then
    printf '第一方插件随仓库分发，不单独启用/停用\n' >&2
    return 1
  fi
  _plugin_enabled_load
  array.contains _PLUGIN_ENABLED_IDS "$id" || {
    printf '%s 不在启用列表里\n' "$id" >&2
    return 1
  }
  for one in "${_PLUGIN_ENABLED_IDS[@]}"; do
    [ "$one" = "$id" ] || kept+=("$one")
  done
  plugin_write_enabled ${kept[@]+"${kept[@]}"} || return 1
  plugin_render || return 1
  plugin_reload
}
