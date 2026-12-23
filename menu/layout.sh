#!/usr/bin/env bash
# layout.sh - 菜单结构：页面表 / 分组 / 配置项 + 菜单项组装与分发（插件归属表在 plugins/menu.conf）

# 同一 shell 里重复 source 直接忽略（与 core/import.sh 的去重语义一致）
declare -p MENU_PAGE_KEYS &> /dev/null && return 0

# 页面表：页名|标签|归属(root|父页名)|说明|能力检查命令（空 = 恒可用；devices/toggles 由第一方插件固定提供内容）
MENU_PAGE_TABLE=(
  'appearance|外观|root|主题 / 壁纸 / 字体|'
  'devices|设备|root|无线网络 / 蓝牙 / 音频输出|'
  'system|系统|root|默认应用 / 后端配置 / 快捷键 / 体检|'
  'plugins|插件|root|插件提供的功能入口|plugin menu --unplaced'
  'toggles|开关|root|插件提供的开关|'
  'about|关于|root|关于|'
  'theme|主题|appearance|换主题|'
  'wallpaper|壁纸|appearance|换壁纸|ui-wallpaper'
  'interface-font|界面字体|appearance|换界面字体|ui-font'
  'terminal-font|终端字体|appearance|换终端字体|ui-font'
  'backends|后端|system|壁纸 / OSD / 截图 / 锁屏后端|sys-backend'
  'keys|快捷键|system|快捷键一览|'
  'doctor|体检|system|体检与修复建议|'
)

# 运行期数组：由上方常量展开初始化
MENU_PAGE_KEYS=()
MENU_PAGE_LABELS=()
MENU_PAGE_DESCS=()
MENU_PAGE_GROUPS=()
MENU_PAGE_AVAIL=()
MENU_ROOT_KEYS=()
MENU_ROOT_LABELS=()
MENU_ITEM_KEYS=()
MENU_ITEM_LABELS=()

# 临时变量带 _MENU_LOAD_ 前缀，source 时清理也不会碰到调用方的同名变量
for _MENU_LOAD_ROW in "${MENU_PAGE_TABLE[@]}"; do
  IFS='|' read -r _MENU_LOAD_KEY _MENU_LOAD_LABEL _MENU_LOAD_GROUP _MENU_LOAD_DESC _MENU_LOAD_AVAIL <<< "$_MENU_LOAD_ROW"
  MENU_PAGE_KEYS+=("$_MENU_LOAD_KEY")
  MENU_PAGE_LABELS+=("$_MENU_LOAD_LABEL")
  MENU_PAGE_DESCS+=("$_MENU_LOAD_DESC")
  MENU_PAGE_GROUPS+=("$_MENU_LOAD_GROUP")
  MENU_PAGE_AVAIL+=("$_MENU_LOAD_AVAIL")
  if [ "$_MENU_LOAD_GROUP" = root ]; then
    MENU_ROOT_KEYS+=("$_MENU_LOAD_KEY")
    MENU_ROOT_LABELS+=("$_MENU_LOAD_LABEL")
  fi
done
unset _MENU_LOAD_ROW _MENU_LOAD_KEY _MENU_LOAD_LABEL _MENU_LOAD_GROUP _MENU_LOAD_DESC _MENU_LOAD_AVAIL

# <页名或标签> → 打印页名；未知返回 1
layout_page_name() {
  local i
  for i in "${!MENU_PAGE_KEYS[@]}"; do
    if [ "${MENU_PAGE_KEYS[$i]}" = "${1:-}" ] || [ "${MENU_PAGE_LABELS[$i]}" = "${1:-}" ]; then
      printf '%s' "${MENU_PAGE_KEYS[$i]}"
      return 0
    fi
  done
  return 1
}

# 可用性结果缓存：按检查命令缓存，避免重复起 omakase
declare -gA _LAYOUT_AVAIL_CACHE=()

_layout_check_available() { # <能力检查命令，如 "ui-font" / "plugin menu --toggles">
  local cmd="${1:-}" rc=0
  [ -n "$cmd" ] || return 0
  if [ -n "${_LAYOUT_AVAIL_CACHE["$cmd"]+x}" ]; then
    return "${_LAYOUT_AVAIL_CACHE["$cmd"]}"
  fi
  local -a args=()
  read -r -a args <<< "$cmd"
  omakase "${args[@]}" --available || rc=$?
  _LAYOUT_AVAIL_CACHE["$cmd"]="$rc"
  return "$rc"
}

# 并行探测一组页面声明的能力检查命令，避免多个 omakase 串行等待；root 为首页各页
_layout_prefetch_group_available() { # <组名|root>
  local i cmd rc pids=() entry
  local -A seen=()
  for i in "${!MENU_PAGE_KEYS[@]}"; do
    [ "${MENU_PAGE_GROUPS[$i]}" = "${1:-}" ] || continue
    cmd="${MENU_PAGE_AVAIL[$i]:-}"
    [ -n "$cmd" ] || continue
    [ -n "${_LAYOUT_AVAIL_CACHE["$cmd"]+x}" ] && continue
    [ -z "${seen["$cmd"]:-}" ] || continue
    seen["$cmd"]=1
    local -a args=()
    read -r -a args <<< "$cmd"
    omakase "${args[@]}" --available &
    pids+=("$cmd:$!")
  done
  for entry in "${pids[@]}"; do
    cmd="${entry%%:*}"
    rc=0
    wait "${entry#*:}" || rc=$?
    _LAYOUT_AVAIL_CACHE["$cmd"]="$rc"
  done
}

# <页名>：对应能力是否可用；不可用则菜单不展示
layout_page_available() {
  local key="${1:-}" i j avail has_child=0
  local -a children=()
  for i in "${!MENU_PAGE_KEYS[@]}"; do
    [ "${MENU_PAGE_KEYS[$i]}" = "$key" ] || continue
    avail="${MENU_PAGE_AVAIL[$i]:-}"
    if [ -n "$avail" ]; then
      _layout_check_available "$avail"
      return
    fi
    for j in "${!MENU_PAGE_KEYS[@]}"; do
      [ "${MENU_PAGE_GROUPS[$j]}" = "$key" ] || continue
      has_child=1
      children+=("${MENU_PAGE_KEYS[$j]}")
      # 任一直接子页恒可用时，整组恒可用，不探测其他子页
      [ -n "${MENU_PAGE_AVAIL[$j]:-}" ] || return 0
    done
    break
  done
  [ "$has_child" = 1 ] || return 0
  for key in "${children[@]}"; do
    layout_page_available "$key" && return 0
  done
  return 1
}

# <组名> → 依次打印该组的「页名<TAB>标签」（按页面表顺序；不可用页不展示）
layout_group_children() {
  local i
  _layout_prefetch_group_available "${1:-}"
  for i in "${!MENU_PAGE_KEYS[@]}"; do
    [ "${MENU_PAGE_GROUPS[$i]}" = "${1:-}" ] || continue
    layout_page_available "${MENU_PAGE_KEYS[$i]}" || continue
    printf '%s\t%s\n' "${MENU_PAGE_KEYS[$i]}" "${MENU_PAGE_LABELS[$i]}"
  done
}

# <页名>：该页可用插件菜单行「id<TAB>label」（按 plugins/menu.conf 顺序，缺依赖的不出）
layout_plugin_rows_for() {
  omakase plugin menu --page "${1:-}"
}

# 未归属的可用插件菜单行（给「插件」页）
layout_plugin_menu_remaining() {
  omakase plugin menu --unplaced
}

# 菜单项表：顺序固定为 页组子项 → 插件归属项 → 配置项 / 调用方追加项
layout_items_begin() {
  MENU_ITEM_KEYS=()
  MENU_ITEM_LABELS=()
}

layout_items_add_group() { # <页面名>
  local key label
  while IFS=$'\t' read -r key label; do
    [ -n "$key" ] && MENU_ITEM_KEYS+=("menu:$key") && MENU_ITEM_LABELS+=("$label")
  done < <(layout_group_children "$1")
}

layout_items_add_plugins() { # <页面名>
  local id label
  while IFS=$'\t' read -r id label; do
    [ -n "$id" ] && MENU_ITEM_KEYS+=("plugin:$id") && MENU_ITEM_LABELS+=("$label")
  done < <(layout_plugin_rows_for "$1")
}

layout_items_print() {
  [ "${#MENU_ITEM_LABELS[@]}" -gt 0 ] || return 0
  printf '%s\n' "${MENU_ITEM_LABELS[@]}"
}

_layout_item_run() { # <键>
  local key="$1"
  case "$key" in
    menu:*) "$OMAKASE_HOME/menu/menu-${key#menu:}.sh" ;;
    plugin:*) omakase plugin run "${key#plugin:}" ;;
    *)
      printf 'omakase menu: 未知菜单项键：%s\n' "$key" >&2
      return 1
      ;;
  esac
}

# page_loop 的 handler：根据最后选中的索引取对应的键执行
layout_item_run_index() { # <选中行> <索引>
  local index="${2:--1}" key
  [ "$index" -ge 0 ] || return 0
  key="${MENU_ITEM_KEYS[$index]:-}"
  [ -n "$key" ] || return 0
  _layout_item_run "$key"
}
