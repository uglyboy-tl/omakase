#!/usr/bin/env bash
# menu-keys.sh - 快捷键页：列出键位（选中即执行）
# 数据来自 `omakase ui-keys`（一行一个「键位<TAB>描述<TAB>命令」）；这里只负责展示与执行。

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/ui.sh"
ui_boot "$@"

ALIGN_CMD="$OMAKASE_HOME/lib/py/column_align.py"

ARGS=()
for arg in "$@"; do
  case "$arg" in
    --gui | --tui) ;;
    *) ARGS+=("$arg") ;;
  esac
done

rows="$(omakase ui-keys "${ARGS[@]+"${ARGS[@]}"}")"
[ -n "$rows" ] || {
  omakase notify -e "没找到可显示的键位（sxhkd 配置为空）"
  exit 1
}

display="$(printf '%s\n' "$rows" | python3 "$ALIGN_CMD")"
choice="$(select_ui -p "快捷键（回车执行）" -d "$display")" || exit 0
[ -n "$choice" ] || exit 0

# 对齐后的行没有 TAB（column_align 用空格补宽），按行号回原始 rows 取第 3 列
index=-1
_list_index_of index "$display" "$choice"
[ "$index" -ge 0 ] || exit 0
cmd="$(printf '%s\n' "$rows" | sed -n "$((index + 1))p" | cut -f3)"
[ -n "$cmd" ] || exit 0
setsid bash -c "$cmd" > /dev/null 2>&1 < /dev/null &
exit "$MENU_EXIT_ALL"
