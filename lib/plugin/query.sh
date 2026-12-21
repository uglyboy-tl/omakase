#!/usr/bin/env bash
# plugin/query.sh - plugin menu / paths：遍历插件目录读字段（定位与扫描在 plugin/common.sh）

import plugin/common

# 可用菜单插件行：一行一个 id<TAB>菜单标签；第一方要无缺依赖，第三方要已启用
_plugin_menu_available_rows() {
  local id dir fp label requires
  while IFS=$'\t' read -r id dir fp _; do
    mapfile -t _PLUGIN_LINES 2> /dev/null < "$dir/plugin.conf" || continue
    plugin_field menu_label
    label="$_PLUGIN_FIELD"
    [ -n "$label" ] || continue
    if plugin_is_first_party "$id" "$fp"; then
      plugin_field requires
      requires="$_PLUGIN_FIELD"
      plugin_deps_missing "$requires" || continue
    else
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

# 首页可见性轻检查：只看用户插件目录里未归属且可用的菜单项（第一方归属静态保证）
_plugin_menu_has_unplaced() {
  local placed_id dir file line id label eid
  local -A placed=() enabled=()
  local -a enabled_ids=()
  _plugin_menu_placements_load
  for placed_id in "${_PLUGIN_PLACED_IDS[@]}"; do placed["$placed_id"]=1; done
  if [ -r "$_PLUGIN_ENABLED_CONF" ]; then
    while IFS= read -r line; do
      case "$line" in
        enabled=*)
          read -r -a enabled_ids <<< "${line#enabled=}" || true
          for eid in "${enabled_ids[@]}"; do enabled["$eid"]=1; done
          break
          ;;
      esac
    done < "$_PLUGIN_ENABLED_CONF"
  fi
  for dir in "$_PLUGIN_USER_DIR"/*/; do
    file="${dir}plugin.conf"
    [ -r "$file" ] || continue
    id=""
    label=""
    while IFS= read -r line; do
      case "$line" in
        id=?*) [ -n "$id" ] || id="${line#id=}" ;;
        menu_label=?*) label="${line#menu_label=}" ;;
      esac
    done < "$file"
    [ -n "$id" ] && [ -n "$label" ] || continue
    [ -n "${placed[$id]:-}" ] && continue
    [ -n "${enabled[$id]:-}" ] || [ -f "$_PLUGIN_REPO_DIR/$id/plugin.conf" ] || continue
    return 0
  done
  return 1
}

plugin_menu_cli() {
  args.init "给菜单用的插件清单：一行一个 id<TAB>菜单标签"
  args.add_options "page" "" "只列该页已归属的插件项（按 plugins/menu.conf 顺序）" "PAGE"
  args.add_options "unplaced" "" "只列未归属的插件项"
  args.add_options "has-unplaced" "" "存在未归属插件项时返回 0，否则 1"
  args.process "$@"
  local page="" mode="all" id label
  local -A label_of=() placed=()
  local -a all_ids=()
  args.get.into page "--page" || true
  args.has "--has-unplaced" && mode="has"
  args.has "--unplaced" && mode="unplaced"
  [ -n "$page" ] && mode="page"
  if [ "$mode" = has ]; then
    _plugin_menu_has_unplaced
    return
  fi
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

# 主题渲染输入：active 插件的 render.conf 目标 + 模板/声明内容校验和（给 ui-theme 消费）
plugin_theme_manifest() {
  local dir app tmpl out reload flags digest cksum_out target
  local -a dirs=() files=() targets=()
  plugin_active_dirs > /dev/null || return 1
  dirs=("${PLUGIN_ACTIVE_DIRS[@]}")
  for dir in "${dirs[@]}"; do
    [ -f "$dir/render.conf" ] || continue
    files+=("$dir/render.conf")
    while IFS='|' read -r app tmpl out reload flags; do
      case "$app" in '' | '#'*) continue ;; esac
      [ -n "$tmpl" ] && [ -n "$out" ] || continue
      case "$tmpl" in
        /* | .. | ../* | */.. | */../*)
          printf '插件 %s 的 render.conf 模板必须是插件目录内的相对路径：%s\n' "${dir##*/}" "$tmpl" >&2
          return 1
          ;;
      esac
      tmpl="$dir/$tmpl"
      if [ -f "$tmpl" ]; then files+=("$tmpl"); fi
      targets+=("$app|$tmpl|$out|$reload|$flags")
    done < "$dir/render.conf"
  done
  if [ "${#files[@]}" -gt 0 ]; then
    cksum_out="$({
      printf '%s\n' "${files[@]}"
      cat "${files[@]}"
    } | cksum)"
  else
    cksum_out="$(cksum < /dev/null)"
  fi
  digest="${cksum_out%% *}"
  printf 'digest\t%s\n' "$digest"
  for target in "${targets[@]}"; do
    printf 'target\t%s\n' "$target"
  done
}

plugin_theme_cli() {
  args.init "主题渲染输入：digest 行 + active 插件的 render.conf 目标"
  args.process "$@"
  plugin_theme_manifest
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
