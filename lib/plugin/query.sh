#!/usr/bin/env bash
# plugin/query.sh - plugin menu / paths：只读查询命令

import plugin/registry plugin/deps

# 可用菜单插件行：一行一个 id<TAB>菜单标签；第一方要无缺依赖，第三方要已启用
_plugin_menu_available_rows() {
  local id dir fp label requires depends
  while IFS=$'\t' read -r id dir fp _; do
    plugin_fields_load "$dir" || continue
    plugin_field menu_label
    label="$_PLUGIN_FIELD"
    [ -n "$label" ] || continue
    requires="${_PLUGIN_FIELDS[requires]-}"
    if [ -n "$requires" ] && ! plugin_deps_missing "$requires"; then continue; fi
    depends="${_PLUGIN_FIELDS[depends]-}"
    if [ -n "$depends" ] && ! plugin_depends_missing "$depends"; then continue; fi
    if ! plugin_is_first_party "$id" "$fp"; then
      plugin_enabled "$id" || continue
    fi
    printf '%s\t%s\n' "$id" "$label"
  done < <(plugin_scan_dirs)
}

# 读仓库 plugins/menu.conf：填写 _PLUGIN_PLACED_IDS / _PLUGIN_PLACED_PAGES，顺序即页内顺序
_plugin_menu_placements_load() {
  declare -ga _PLUGIN_PLACED_IDS=() _PLUGIN_PLACED_PAGES=()
  local file="$_PLUGIN_REPO_DIR/menu.conf" line id page
  [ -r "$file" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line#"${line%%[![:space:]]*}"}"
    case "$line" in '' | '#'*) continue ;; esac
    IFS='|' read -r id page _ <<< "$line"
    [ -n "$id" ] && [ -n "$page" ] || continue
    _PLUGIN_PLACED_IDS+=("$id")
    _PLUGIN_PLACED_PAGES+=("$page")
  done < "$file"
}

_plugin_menu_rows() { # <all|unplaced|page|toggles> <page>
  local mode="$1" page="$2" id label
  if [ "$mode" = toggles ]; then
    import plugin/toggle
    _toggle_list
    return 0
  fi
  local -A label_of=() placed=()
  local -a all_ids=()
  _plugin_menu_placements_load
  while IFS=$'\t' read -r id label; do
    [ -n "$id" ] || continue
    all_ids+=("$id")
    label_of["$id"]="$label"
  done < <(_plugin_menu_available_rows)
  local i
  for i in "${!_PLUGIN_PLACED_IDS[@]}"; do
    placed["${_PLUGIN_PLACED_IDS[$i]}"]=1
    if [ "$mode" = page ] && [ "${_PLUGIN_PLACED_PAGES[$i]}" = "$page" ] && [ -n "${label_of[${_PLUGIN_PLACED_IDS[$i]}]:-}" ]; then
      printf '%s\t%s\n' "${_PLUGIN_PLACED_IDS[$i]}" "${label_of[${_PLUGIN_PLACED_IDS[$i]}]}"
    fi
  done
  [ "$mode" = page ] && return 0
  for id in "${all_ids[@]}"; do
    if [ -n "${placed[$id]:-}" ]; then
      [ "$mode" = all ] && printf '%s\t%s\n' "$id" "${label_of[$id]}"
    elif [ "$mode" = unplaced ] || [ "$mode" = all ]; then
      printf '%s\t%s\n' "$id" "${label_of[$id]}"
    fi
  done
  return 0
}

plugin_menu_cli() {
  args.init "给菜单用的插件数据：菜单项或开关清单"
  args.add_options "page" "" "只列该页已归属的插件项（按 plugins/menu.conf 顺序）" "PAGE"
  args.add_options "unplaced" "" "只列未归属的插件项"
  args.add_options "toggles" "" "列出可用开关与状态：id<TAB>名称<TAB>0|1"
  args.add_options "available" "" "只判断本次查询是否有结果（有返回 0，无返回 1）"
  args.process "$@"
  local page="" mode="all"
  args.get.into page "--page" || true
  args.has "--toggles" && mode="toggles"
  args.has "--unplaced" && mode="unplaced"
  [ -n "$page" ] && mode="page"
  if args.has "--available"; then
    [ -n "$(_plugin_menu_rows "$mode" "$page")" ]
    return
  fi
  _plugin_menu_rows "$mode" "$page"
}

# 只给第一方（第三方键位走 plugin assemble，setup 不重复链）
plugin_paths_cli() {
  args.init "第一方插件里某个文件的 id 与路径"
  args.add_options "ARG" "文件名" "如 bindings.sxhkd"
  args.process "$@"
  local _args_name
  args.args _args_name
  declare -n pos="$_args_name"
  local name="${pos[0]:-}"
  [ -n "$name" ] || {
    printf '用法: omakase plugin paths <文件名>\n' >&2
    return 1
  }
  local id dir fp
  while IFS=$'\t' read -r id dir fp _; do
    [ -f "$dir/$name" ] || continue
    plugin_is_first_party "$id" "$fp" || continue
    printf '%s\t%s\n' "$id" "$dir/$name"
  done < <(plugin_scan_dirs)
}
