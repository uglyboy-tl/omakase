#!/usr/bin/env bash
# plugin/run.sh - 运行与别名：「plugin run」的执行、alias 反查、菜单清单、接线检查

import plugin/alias
import plugin/state
import plugin/assemble

# 第一方随仓库分发，不受启用列表约束；第三方要显式启用。run 与开关共用
plugin_ready() { # <id>
  plugin_first_party "$1" && return 0
  plugin_enabled "$1" && return 0
  printf '%s 插件未启用（omakase plugin enable %s）\n' "$1" "$1" >&2
  return 1
}

plugin_run() {
  local id="${1:-}" dir bin missing
  shift || true
  [ -n "$id" ] || {
    printf '用法: omakase plugin run <id> [参数…]\n' >&2
    return 1
  }
  if ! dir="$(plugin_dir "$id")"; then
    printf '未知插件：%s\n' "$id" >&2
    return 1
  fi
  plugin_ready "$id" || return 1
  missing="$(plugin_missing_deps "$id")"
  if [ -n "$missing" ]; then
    printf '%s 缺依赖：%s\n' "$id" "$missing" >&2
    return 1
  fi
  bin="$(plugin_field "$id" bin)"
  plugin_bin_inside_dir "$bin" || {
    printf '%s 的 bin 不能是路径：%s\n' "$id" "$bin" >&2
    return 1
  }
  [ -n "$bin" ] && [ -x "$dir/$bin" ] || {
    printf '%s 没有可执行的实现（bin=%s）\n' "$id" "$bin" >&2
    return 1
  }
  exec "$dir/$bin" "$@"
}

# 插件子命令的统一处理：args.dispatch 会把当前子命令名放进 _ARGS_CURRENT_SUBCOMMAND，
# 别名先反查回插件 id，再交给 plugin_run（启用/依赖/bin 的校验都在那里）
plugin_dispatch() {
  local name="${_ARGS_CURRENT_SUBCOMMAND:-}" id
  id="$(plugin_for_alias "$name")" || {
    printf 'omakase: 未知插件别名 %s\n' "$name" >&2
    return 1
  }
  plugin_run "$id" "$@"
}

# 每个插件目录里存在的某个文件（按覆盖优先级），"<id>\t<绝对路径>" 一行一条；
# 身份用 plugin.conf 的 id，目录名只是位置。
plugin_paths_with_id() {
  local id dir
  while IFS= read -r id; do
    dir="$(plugin_dir "$id")" || continue
    [ -f "$dir/$1" ] && printf '%s\t%s\n' "$id" "$dir/$1"
  done < <(plugin_ids)
}

# 命令别名：plugin.conf 里 `alias=shot`（空格分隔可多个），
# 让 `omakase shot` 这类老命令落回插件，系统侧不必维护插件名单。
plugin_for_alias() {
  local id a
  while IFS= read -r id; do
    for a in $(plugin_field "$id" alias); do
      [ "$a" = "$1" ] && {
        printf '%s' "$id"
        return 0
      }
    done
  done < <(plugin_ids)
  return 1
}

plugin_menu_ids() {
  local id
  while IFS= read -r id; do
    plugin_kinds_has "$id" menu || continue
    if plugin_first_party "$id"; then
      [ -z "$(plugin_missing_deps "$id")" ] && printf '%s\n' "$id"
    else
      plugin_enabled "$id" && printf '%s\n' "$id"
    fi
  done < <(plugin_ids)
}

plugin_wired() {
  local id="$1"
  if plugin_kinds_has "$id" bar-widget; then
    grep -qx "; omakase plugin: $id" "$PLUGINS_POLYBAR_OUT" 2> /dev/null || return 1
  fi
  if plugin_kinds_has "$id" bindings; then
    grep -qx "# omakase plugin: $id" "$PLUGINS_SXHKD_OUT" 2> /dev/null || return 1
  fi
  return 0
}
