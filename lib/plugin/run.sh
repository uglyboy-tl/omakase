#!/usr/bin/env bash
# plugin/run.sh - `omakase plugin run`：按 id 找插件 → 校验启用/依赖/bin → exec
#
# 定位与依赖检查在 registry/deps；不加载 config/path 那一套。

import plugin/registry plugin/deps

plugin_run_cli() {
  local id="${1:-}" requires depends
  [ -n "$id" ] || {
    printf '用法: omakase plugin run <id> [参数…]\n' >&2
    return 1
  }
  shift

  if ! plugin_find "$id"; then
    printf '未知插件：%s\n' "$id" >&2
    return 1
  fi
  plugin_require_enabled "$id" || return 1

  requires="${_PLUGIN_FIELDS[requires]-}"
  if [ -n "$requires" ] && ! plugin_deps_missing "$requires"; then
    printf '%s 缺依赖：%s\n' "$id" "$_PLUGIN_MISSING" >&2
    return 1
  fi
  depends="${_PLUGIN_FIELDS[depends]-}"
  if [ -n "$depends" ] && ! plugin_depends_missing "$depends"; then
    printf '%s 缺插件依赖：%s\n' "$id" "$_PLUGIN_DEPENDS_MISSING" >&2
    return 1
  fi

  plugin_field bin
  plugin_exec "$id" "$_PLUGIN_DIR" "$_PLUGIN_FIELD" "$@"
}

# <id> <dir> <bin> [参数...]：校验 bin 在目录内可执行后 exec（plugin run 与 alias 共用）
plugin_exec() {
  local id="$1" dir="$2" bin="$3"
  shift 3
  case "$bin" in
    */* | *..*)
      printf '%s 的 bin 不能是路径：%s\n' "$id" "$bin" >&2
      return 1
      ;;
  esac
  [ -n "$bin" ] && [ -x "$dir/$bin" ] || {
    printf '%s 没有可执行的实现（bin=%s）\n' "$id" "$bin" >&2
    return 1
  }
  exec "$dir/$bin" "$@"
}
