#!/usr/bin/env bash
# page.sh - 菜单页面流程：页面入口、单选项页、菜单循环、内容查看包装

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/../lib/core/import.sh"
import core/args core/path core/console

source "${BASH_SOURCE[0]%/*}/ui.sh"

# 菜单只依赖 core，不能 import lib/log；这里保留与 log.trim 相同的截断上限
_page_log_trim() { # <路径>
  local file="$1" size keep_file
  [ -f "$file" ] || return 0
  size="$(stat -c %s "$file" 2> /dev/null)" || return 0
  [ "$size" -gt 262144 ] || return 0
  keep_file="$file.trim"
  tail -c 131072 "$file" | tail -n +2 > "$keep_file" 2> /dev/null || {
    rm -f "$keep_file"
    return 0
  }
  [ -s "$keep_file" ] || tail -c 131072 "$file" > "$keep_file" 2> /dev/null
  cat "$keep_file" > "$file" || {
    rm -f "$keep_file"
    return 0
  }
  rm -f "$keep_file"
}

# GUI 菜单的 stdout/stderr 落到日志文件；路径/重定向原语来自 core
_page_log_redirect() {
  local dir="${OMAKASE_LOG_DIR:-}" file name="${0##*/}"
  name="${name%.sh}"
  [ -n "$dir" ] || path.log_dir dir
  file="$dir/$name.log"
  _page_log_trim "$file"
  console.epipe.init "$file"
}

# 页面入口的后端准备：解析 --gui/--tui 并加载适配器；GUI 后端把输出收进日志
page_ui_init() {
  ui_init
  if ui_supports log_redirect; then
    _page_log_redirect
  fi
}

# 页面初始化：解析本页参数（界面参数由 ui_add_args 统一注册）再开界面
page_boot() { # [本页参数...]
  args.init
  ui_add_args
  args.process "$@"
  page_ui_init
}

# 取一页要的数据：当前值 / 列表 / 图标选项。三个查询互不依赖，一起并行。
# 结果放在 _PICK_* 里（bash 函数只能这样回传多个值）。<命令数组变量名> 用 nameref 传。
_page_pick_fetch() {
  local -n pick_cmd="$1" # 不能也叫 cmd：与实参同名会变成循环引用
  _PICK_TMP="$(mktemp -d)"
  _PICK_CURRENT=""
  _PICK_ITEMS=""
  _PICK_ICON_OPT=()

  local cur_f="$_PICK_TMP/cur" list_f="$_PICK_TMP/list" icons_f="$_PICK_TMP/icons"
  local preview="" batch_pid="" batch_rc=0 cur_pid list_pid
  "${pick_cmd[@]}" --current > "$cur_f" 2> /dev/null &
  cur_pid=$!
  "${pick_cmd[@]}" --list > "$list_f" 2> /dev/null &
  list_pid=$!
  if ui_supports preview; then
    if ui_supports icons; then
      "${pick_cmd[@]}" --preview all > "$icons_f" 2> /dev/null &
      batch_pid=$!
    else
      # fzf 等只有预览窗格的后端：逐行查，不额外跑一次 --preview all
      printf -v preview '%q ' "${pick_cmd[@]}"
      _PICK_ICON_OPT=(-i "${preview}--preview {}")
    fi
  fi
  wait "$cur_pid" || true
  wait "$list_pid" || true
  [ -z "$batch_pid" ] || wait "$batch_pid" || batch_rc=$?
  _PICK_CURRENT="$(< "$cur_f")"
  _PICK_ITEMS="$(< "$list_f")"
  [ -n "$batch_pid" ] || return 0

  # 批量取数本身失败（例如缺 ImageMagick）：不能当「不支持批量」退回逐行，
  # 那会为每一行重复一次同样的错（通知刷屏）
  if [ "$batch_rc" -ne 0 ]; then
    return 0
  fi

  if [ -s "$icons_f" ]; then
    _PICK_ICON_OPT=(-I "$icons_f")
  else
    # 命令不支持 `--preview all`（如字体样张要真渲染）：退回逐行 -i，由选择器并行跑
    printf -v preview '%q ' "${pick_cmd[@]}"
    _PICK_ICON_OPT=(-i "${preview}--preview {}")
  fi
}

# 单选项页：显示当前值，选中就执行 <命令> <选中项>；Esc 退出整个菜单栈，← 返回上一级。
# <命令> 要能响应 --current / --list / --preview <项|all>，切换命令是 <命令> <选中项>。
page_pick() { # <名词> <命令...>
  local what="$1"
  shift
  local -a cmd=("$@")
  # 显式置空：`local x` 只声明不赋值，配 `set -u` 时 "`$x`" 会报未绑定
  local current="" choice=""

  _page_pick_fetch cmd
  current="$_PICK_CURRENT"

  while true; do
    local rc=0
    choice="$(ui_select \
      -p "当前$what：${current:-无}" \
      -d "$_PICK_ITEMS" \
      -s "$current" \
      "${_PICK_ICON_OPT[@]}")" || rc=$?
    if [ "$rc" -eq "$UI_EXIT_ALL" ]; then
      rm -rf "$_PICK_TMP"
      exit "$UI_EXIT_ALL"
    fi
    if [ "$rc" -ne 0 ] || [ -z "$choice" ]; then
      rm -rf "$_PICK_TMP"
      exit 0
    fi
    "${cmd[@]}" "$choice" || continue
    current="$choice"
  done
}

page_loop() {
  local root=0 prompt="$1" items_cmd="$2" handler="$3"
  shift 3
  [ "${1:-}" = "--root" ] && root=1

  # 记住上次选中项的“位”而非内容：内容会随状态变（如开关的开/关标签）。
  local last_idx=-1

  while true; do
    local items choice sel="" rc=0
    items="$("$items_cmd")"
    # 空列表不弹窗：插件页可能一个 menu_label 都没有，主题/壁纸页也可能没装图集
    [ -n "$items" ] || {
      printf 'omakase menu: %s页没有任何可选项\n' "$prompt" >&2
      return 2
    }

    [ "$last_idx" -ge 0 ] && ui_line_at sel "$items" "$last_idx"

    choice=$(ui_select -p "$prompt" -d "$items" -s "$sel") || rc=$?
    if [ "$rc" -eq "$UI_EXIT_ALL" ]; then
      [ "$root" -eq 1 ] && exit 0 || exit "$UI_EXIT_ALL"
    fi
    [ "$rc" -eq 0 ] || return 0
    [ -n "$choice" ] || return 0

    ui_index_of last_idx "$items" "$choice"

    "$handler" "$choice" "$last_idx" || rc=$?
    if [ "$rc" -eq "$UI_EXIT_ALL" ]; then
      [ "$root" -eq 1 ] && exit 0 || exit "$UI_EXIT_ALL"
    elif [ "$rc" -ne 0 ]; then
      return "$rc"
    fi
  done
}
