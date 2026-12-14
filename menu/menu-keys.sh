#!/usr/bin/env bash
# menu-keys.sh - 快捷键页：列出键位（选中即执行）
# 数据来自 `omakase ui-keys`（一行一个「键位<TAB>描述<TAB>命令」）；这里只负责展示与执行。

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/ui.sh"
page_boot "快捷键页：列出键位，选中即执行" "$@"

ALIGN_CMD="$OMAKASE_HOME/lib/python/column_align.py"

rows="$(omakase ui-keys)"
[ -n "$rows" ] || {
  omakase notify -e "没找到可显示的键位（sxhkd 配置为空）"
  exit 1
}

display="$(printf '%s\n' "$rows" | python3 "$ALIGN_CMD")"
choice="$(select_ui -p "快捷键（回车执行）" -d "$display")" || exit 0
[ -n "$choice" ] || exit 0

# 对齐只补前两列的空白，TAB 仍在（第 3 列起原是 TAB 分隔）；按行号回原始 rows 取命令
index=-1
_list_index_of index "$display" "$choice"
[ "$index" -ge 0 ] || exit 0
mapfile -t raw_rows <<< "$rows"
cmd="${raw_rows[index]}"
cmd="${cmd#*$'\t'}"
cmd="${cmd#*$'\t'}"
[ -n "$cmd" ] || exit 0
setsid bash -c "$cmd" > /dev/null 2>&1 < /dev/null &
exit "$MENU_EXIT_ALL"
