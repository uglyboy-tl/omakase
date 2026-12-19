#!/usr/bin/env bash
# pages.sh - 菜单结构：页面表 / 分组 / 配置项 + 菜单项组装与分发（插件归属表在 plugins/menu.conf）

# 同一 shell 里重复 source 直接忽略（与 core/import.sh 的去重语义一致）
declare -p MENU_PAGE_KEYS &> /dev/null && return 0

# 页面表：页名|标签|归属(root|父页名)|说明
MENU_PAGE_TABLE=(
  'appearance|外观|root|主题 / 壁纸 / 字体'
  'devices|设备|root|无线网络 / 蓝牙 / 音频输出'
  'system|系统|root|默认应用 / 后端配置 / 快捷键 / 体检'
  'plugins|插件|root|插件提供的功能入口'
  'toggles|开关|root|插件提供的开关'
  'about|关于|root|关于'
  'theme|主题|appearance|换主题'
  'wallpaper|壁纸|appearance|换壁纸'
  'interface-font|界面字体|appearance|换界面字体'
  'terminal-font|终端字体|appearance|换终端字体'
  'keys|快捷键|system|快捷键一览'
  'doctor|体检|system|体检与修复建议'
)

# 插件菜单归属是官方声明，放在 plugins/menu.conf（id|父页面，顺序即页内顺序）；
# 首次用到时再读文件，首页根路由不付出 I/O。
MENU_PLUGIN_PLACEMENTS=()
_MENU_PLUGIN_PLACEMENTS_LOADED=0
_menu_load_placements() {
  [ "$_MENU_PLUGIN_PLACEMENTS_LOADED" = 1 ] && return 0
  _MENU_PLUGIN_PLACEMENTS_LOADED=1
  local repo file line
  repo="${PLUGINS_REPO_DIR:-${OMAKASE_PLUGIN_REPO_DIR:-${OMAKASE_HOME:-}/plugins}}"
  file="$repo/menu.conf"
  [ -r "$file" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line#"${line%%[![:space:]]*}"}"
    case "$line" in '' | '#'*) continue ;; esac
    MENU_PLUGIN_PLACEMENTS+=("$line")
  done < "$file"
}

# 页面追加的配置项：页面名|配置键|标签|候选命令（omakase 选项，一行一个候选）
MENU_CONFIG_ITEMS=(
  'system|wallpaper_command|壁纸后端|ui-wallpaper --choices'
  'system|locker_command|锁屏后端|sys-screensaver --choices'
  'system|osd|OSD 后端|notify --choices'
  'system|screenshot_tool|截图后端|screenshot --choices'
)

# 运行期数组：由上方常量展开初始化
MENU_PAGE_KEYS=()
MENU_PAGE_LABELS=()
MENU_PAGE_DESCS=()
MENU_PAGE_GROUPS=()
MENU_ROOT_KEYS=()
MENU_ROOT_LABELS=()
MENU_ITEM_KEYS=()
MENU_ITEM_LABELS=()

# 临时变量带 _MENU_LOAD_ 前缀，source 时清理也不会碰到调用方的同名变量
for _MENU_LOAD_ROW in "${MENU_PAGE_TABLE[@]}"; do
  IFS='|' read -r _MENU_LOAD_KEY _MENU_LOAD_LABEL _MENU_LOAD_GROUP _MENU_LOAD_DESC <<< "$_MENU_LOAD_ROW"
  MENU_PAGE_KEYS+=("$_MENU_LOAD_KEY")
  MENU_PAGE_LABELS+=("$_MENU_LOAD_LABEL")
  MENU_PAGE_DESCS+=("$_MENU_LOAD_DESC")
  MENU_PAGE_GROUPS+=("$_MENU_LOAD_GROUP")
  if [ "$_MENU_LOAD_GROUP" = root ]; then
    MENU_ROOT_KEYS+=("$_MENU_LOAD_KEY")
    MENU_ROOT_LABELS+=("$_MENU_LOAD_LABEL")
  fi
done
unset _MENU_LOAD_ROW _MENU_LOAD_KEY _MENU_LOAD_LABEL _MENU_LOAD_GROUP _MENU_LOAD_DESC

# <页名或标签> → 打印页名；未知返回 1
menu_page_name() {
  local i
  for i in "${!MENU_PAGE_KEYS[@]}"; do
    if [ "${MENU_PAGE_KEYS[$i]}" = "${1:-}" ] || [ "${MENU_PAGE_LABELS[$i]}" = "${1:-}" ]; then
      printf '%s' "${MENU_PAGE_KEYS[$i]}"
      return 0
    fi
  done
  return 1
}

# <组名> → 依次打印该组的「页名<TAB>标签」（按页面表顺序）
menu_group_children() {
  local i
  for i in "${!MENU_PAGE_KEYS[@]}"; do
    [ "${MENU_PAGE_GROUPS[$i]}" = "${1:-}" ] || continue
    printf '%s\t%s\n' "${MENU_PAGE_KEYS[$i]}" "${MENU_PAGE_LABELS[$i]}"
  done
}

# <id>：插件 id 是否已在 plugins/menu.conf 里声明
menu_plugin_placed() {
  local row id page
  _menu_load_placements
  for row in "${MENU_PLUGIN_PLACEMENTS[@]}"; do
    IFS='|' read -r id page <<< "$row"
    [ "$id" = "${1:-}" ] && return 0
  done
  return 1
}

# <页名>：该页声明的插件 id（按声明顺序）
menu_plugin_ids_for() {
  local row id page
  _menu_load_placements
  for row in "${MENU_PLUGIN_PLACEMENTS[@]}"; do
    IFS='|' read -r id page <<< "$row"
    [ "$page" = "${1:-}" ] && printf '%s\n' "$id"
  done
}

# <页名>：该页可用插件菜单行「id<TAB>label」（按声明顺序，缺依赖的不出）
menu_plugin_rows_for() {
  local id label
  local -A labels=()
  while IFS=$'\t' read -r id label; do
    [ -n "$id" ] && labels["$id"]="$label"
  done < <(omakase plugin menu)
  local -a ids=()
  mapfile -t ids < <(menu_plugin_ids_for "$1")
  for id in "${ids[@]}"; do
    [ -n "${labels[$id]:-}" ] && printf '%s\t%s\n' "$id" "${labels[$id]}"
  done
}

# 未在 plugins/menu.conf 里的可用插件菜单行（给「插件」页）
menu_plugin_menu_remaining() {
  local id label
  while IFS=$'\t' read -r id label; do
    [ -n "$id" ] || continue
    menu_plugin_placed "$id" && continue
    printf '%s\t%s\n' "$id" "$label"
  done < <(omakase plugin menu)
}

# 首页是否显示「插件」页：第一方菜单都在 plugins/menu.conf，剩余只可能来自用户插件目录。
# 不调 omakase plugin menu（首页热路径），只做与 plugin_menu_cli 一致的轻量判断：
# 有 menu_label、未归属、第三方已启用；坏 id/缺依赖等交给 doctor。
menu_plugins_visible() {
  local config_dir="${SCRIPT_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/omakase}"
  local user_dir="${PLUGINS_USER_DIR:-${OMAKASE_PLUGIN_USER_DIR:-$config_dir/plugins}}"
  local enabled_conf="${PLUGINS_CONF:-$config_dir/plugins.conf}"
  local repo_dir="${PLUGINS_REPO_DIR:-${OMAKASE_PLUGIN_REPO_DIR:-${OMAKASE_HOME:-}/plugins}}"
  local dir file line id label eid
  local -A enabled=()
  local -a enabled_ids=()
  if [ -r "$enabled_conf" ]; then
    while IFS= read -r line; do
      case "$line" in
        enabled=*)
          read -r -a enabled_ids <<< "${line#enabled=}" || true
          for eid in "${enabled_ids[@]}"; do enabled["$eid"]=1; done
          break
          ;;
      esac
    done < "$enabled_conf"
  fi
  for dir in "$user_dir"/*/; do
    file="${dir}plugin.conf"
    [ -r "$file" ] || continue
    id="" label=""
    while IFS= read -r line; do
      case "$line" in
        id=?*) [ -n "$id" ] || id="${line#id=}" ;;
        menu_label=?*) label="${line#menu_label=}" ;;
      esac
    done < "$file"
    [ -n "$id" ] && [ -n "$label" ] || continue
    menu_plugin_placed "$id" && continue
    [ -n "${enabled[$id]:-}" ] || [ -f "$repo_dir/$id/plugin.conf" ] || continue
    return 0
  done
  return 1
}

# 菜单项表：顺序固定为 页组子项 → 插件归属项 → 配置项 / 调用方追加项
menu_items_begin() {
  MENU_ITEM_KEYS=()
  MENU_ITEM_LABELS=()
}

menu_items_add_group() { # <页面名>
  local key label
  while IFS=$'\t' read -r key label; do
    [ -n "$key" ] && MENU_ITEM_KEYS+=("menu:$key") && MENU_ITEM_LABELS+=("$label")
  done < <(menu_group_children "$1")
}

menu_items_add_plugins() { # <页面名>
  local id label
  while IFS=$'\t' read -r id label; do
    [ -n "$id" ] && MENU_ITEM_KEYS+=("plugin:$id") && MENU_ITEM_LABELS+=("$label")
  done < <(menu_plugin_rows_for "$1")
}

menu_items_add_config() { # <页面名>
  local row page key label
  for row in "${MENU_CONFIG_ITEMS[@]}"; do
    IFS='|' read -r page key label _ <<< "$row"
    [ "$page" = "${1:-}" ] || continue
    MENU_ITEM_KEYS+=("config:$key")
    MENU_ITEM_LABELS+=("$label")
  done
}

menu_items_add() { # <键> <标签>
  MENU_ITEM_KEYS+=("$1")
  MENU_ITEM_LABELS+=("$2")
}

menu_items_print() {
  [ "${#MENU_ITEM_LABELS[@]}" -gt 0 ] || return 0
  printf '%s\n' "${MENU_ITEM_LABELS[@]}"
}

# <键>：按 MENU_CONFIG_ITEMS 声明的候选命令（omakase 参数）取候选，一行一个
_menu_config_choices() {
  local row key cmd
  local -a argv=()
  for row in "${MENU_CONFIG_ITEMS[@]}"; do
    IFS='|' read -r _ key _ cmd <<< "$row"
    [ "$key" = "${1:-}" ] || continue
    read -r -a argv <<< "$cmd"
    omakase "${argv[@]}"
    return
  done
  return 1
}

_menu_item_run() { # <键> <标签>
  local key="$1" label="${2:-}"
  case "$key" in
    menu:*) "$OMAKASE_HOME/menu/menu-${key#menu:}.sh" ;;
    plugin:*) omakase plugin run "${key#plugin:}" ;;
    config:*)
      local config_key="${key#config:}" choices
      choices="$(_menu_config_choices "$config_key")" || return 1
      "$OMAKASE_HOME/menu/menu-system-config.sh" "$config_key" "$label" "$choices"
      ;;
    *)
      printf 'omakase menu: 未知菜单项键：%s\n' "$key" >&2
      return 1
      ;;
  esac
}

# menu_loop 的 handler：根据最后选中的索引取对应的键与标签执行
menu_item_run_index() { # <选中行> <索引>
  local index="${2:--1}" key label
  [ "$index" -ge 0 ] || return 0
  key="${MENU_ITEM_KEYS[$index]:-}"
  label="${MENU_ITEM_LABELS[$index]:-}"
  [ -n "$key" ] || return 0
  _menu_item_run "$key" "$label"
}
