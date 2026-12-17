#!/usr/bin/env bash
# pages.sh - 页面表：唯一来源，生成根页项、系统页项、子命令注册与页名/标签解析
# 字段：页名|标签|归属(root|system)|说明

# 同一 shell 里重复 source 直接忽略（与 core/import.sh 的去重语义一致）
declare -p MENU_PAGE_KEYS &> /dev/null && return 0

MENU_PAGE_TABLE=(
  'theme|主题|root|换主题'
  'wallpaper|壁纸|root|换壁纸'
  'terminal-font|终端字体|root|换终端字体'
  'system|系统|root|系统设置'
  # plugins 页在没有任何插件菜单项时由 menu-system.sh 隐藏
  'plugins|插件功能|system|插件提供的功能入口'
  'toggles|功能开关|system|插件提供的开关'
  'keys|快捷键|system|快捷键一览'
  'doctor|体检|system|体检与修复建议'
  'about|关于|root|关于'
)

MENU_PAGE_KEYS=()
MENU_PAGE_LABELS=()
MENU_PAGE_DESCS=()
MENU_ROOT_LABELS=()
MENU_SYSTEM_KEYS=()
MENU_SYSTEM_LABELS=()

# 临时变量带 _MENU_LOAD_ 前缀，source 时清理也不会碰到调用方的同名变量
for _MENU_LOAD_ROW in "${MENU_PAGE_TABLE[@]}"; do
  IFS='|' read -r _MENU_LOAD_KEY _MENU_LOAD_LABEL _MENU_LOAD_GROUP _MENU_LOAD_DESC <<< "$_MENU_LOAD_ROW"
  MENU_PAGE_KEYS+=("$_MENU_LOAD_KEY")
  MENU_PAGE_LABELS+=("$_MENU_LOAD_LABEL")
  MENU_PAGE_DESCS+=("$_MENU_LOAD_DESC")
  case "$_MENU_LOAD_GROUP" in
    root) MENU_ROOT_LABELS+=("$_MENU_LOAD_LABEL") ;;
    system)
      MENU_SYSTEM_KEYS+=("$_MENU_LOAD_KEY")
      MENU_SYSTEM_LABELS+=("$_MENU_LOAD_LABEL")
      ;;
    *)
      printf '未知的页面归属：%s（%s）\n' "$_MENU_LOAD_GROUP" "$_MENU_LOAD_KEY" >&2
      return 1
      ;;
  esac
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
