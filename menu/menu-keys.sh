#!/usr/bin/env bash
# menu-keys.sh - 快捷键页：列出键位（选中即执行）
# 数据来自 `omakase ui-keys`（一行一个「键位<TAB>描述<TAB>命令」）；这里只负责展示与执行。

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/ui.sh"
page_boot "快捷键页：列出键位，选中即执行" "$@"

if [ "${SELECTOR_UI:-}" = gui ]; then
  rows="$(omakase ui-keys)"
else
  # fzf 在终端里不认 tab-stops：一次调用拿对齐后的显示行（附隐藏的原始命令列）
  rows="$(omakase ui-keys --align)"
fi
[ -n "$rows" ] || {
  omakase notify -e "没找到可显示的键位（sxhkd 配置为空）"
  exit 1
}

if [ "${SELECTOR_UI:-}" = gui ]; then
  # rofi 的 element-text tab-stops 直接按 TSV 的 TAB 对齐三列，原始行就是候选行；
  # 必须校验选中行确实来自候选（rofi 允许输入自定义行），不能把任意文本当命令执行
  rc=0
  cmd="$(select_ui -p "快捷键（回车执行）" -d "$rows")" || rc=$?
  [ "$rc" -eq "$MENU_EXIT_ALL" ] && exit "$MENU_EXIT_ALL"
  [ "$rc" -eq 0 ] || exit 0
  [[ $'\n'"$rows"$'\n' == *$'\n'"$cmd"$'\n'* ]] || exit 0
  # 原始行是「键位<TAB>描述<TAB>命令」，剥掉前两列
  cmd="${cmd#*$'\t'}"
  cmd="${cmd#*$'\t'}"
else
  display=""
  commands=()
  while IFS=$'\x1f' read -r line item_cmd; do
    display+="${display:+$'\n'}$line"
    commands+=("$item_cmd")
  done <<< "$rows"
  rc=0
  choice="$(select_ui -p "快捷键（回车执行）" -d "$display")" || rc=$?
  [ "$rc" -eq "$MENU_EXIT_ALL" ] && exit "$MENU_EXIT_ALL"
  [ "$rc" -eq 0 ] || exit 0
  index=-1
  _list_index_of index "$display" "$choice"
  [ "$index" -ge 0 ] || exit 0
  cmd="${commands[index]}"
fi
[ -n "$cmd" ] || exit 0
setsid bash -c "$cmd" > /dev/null 2>&1 < /dev/null &
exit "$MENU_EXIT_ALL"
