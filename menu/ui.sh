#!/usr/bin/env bash
# ui.sh - 菜单页面框架：会话入口、单选项页、菜单循环（选择器在 selector.sh；页面表/菜单项在 pages.sh）

set -euo pipefail

source "${BASH_SOURCE[0]%/*}/../lib/core/import.sh"
import core/args core/path core/console

source "${BASH_SOURCE[0]%/*}/selector.sh"

# 菜单只依赖 core，不能 import lib/log；这里保留与 log.trim 相同的截断上限
_ui_log_trim() { # <路径>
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
_ui_log_redirect() {
  local dir="${OMAKASE_LOG_DIR:-}" file name="${0##*/}"
  name="${name%.sh}"
  [ -n "$dir" ] || path.log_dir dir
  file="$dir/$name.log"
  _ui_log_trim "$file"
  console.epipe.init "$file"
}

# 选择界面：调用方的 args 解析过 --gui/--tui；默认 tui（selector.sh 已初始化并 export）
ui_boot() {
  args.has "--gui" && export SELECTOR_UI=gui
  args.has "--tui" && export SELECTOR_UI=tui
  if [ "$SELECTOR_UI" = gui ]; then
    _ui_log_redirect
  fi
}

# 页面开头：解析本页参数（--gui/--tui 由 ui_boot 读）再开界面。所有 menu-*.sh 的第一句
page_boot() { # [本页参数...]
  args.init
  args.add_options "gui" "" "用 rofi"
  args.add_options "tui" "" "用 fzf（默认）"
  args.process "$@"
  ui_boot
}

# 取一页要的数据：当前值 / 列表 / 图标选项。三个查询互不依赖，一起并行。
# 结果放在 _PICK_* 里（bash 函数只能这样回传多个值）。<命令数组变量名> 用 nameref 传。
_pick_fetch() {
  local -n pick_cmd="$1" # 不能也叫 cmd：与实参同名会变成循环引用
  local tmp="${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}"
  [ -d "$tmp" ] && [ -w "$tmp" ] || tmp="${TMPDIR:-/tmp}"
  _PICK_CURRENT=""
  _PICK_ITEMS=""
  _PICK_ICON_FILE=""
  _PICK_ICON_OPT=()

  local cur_f="$tmp/omakase-pick-cur.$$" list_f="$tmp/omakase-pick-list.$$" icons_f="$tmp/omakase-pick-icons.$$"
  local preview=""
  # 图标只有 rofi 会画：fzf 不取预览，也就不用这次子进程
  local want_icons=0 batch_pid="" batch_rc=0 cur_pid list_pid
  "${pick_cmd[@]}" --current > "$cur_f" 2> /dev/null &
  cur_pid=$!
  "${pick_cmd[@]}" --list > "$list_f" 2> /dev/null &
  list_pid=$!
  if [ "${SELECTOR_UI:-}" = gui ]; then
    want_icons=1
    "${pick_cmd[@]}" --preview all > "$icons_f" 2> /dev/null &
    batch_pid=$!
  fi
  wait "$cur_pid" || true
  wait "$list_pid" || true
  [ -z "$batch_pid" ] || wait "$batch_pid" || batch_rc=$?
  _PICK_CURRENT="$(< "$cur_f")"
  _PICK_ITEMS="$(< "$list_f")"
  rm -f "$cur_f" "$list_f"
  [ "$want_icons" = 1 ] || return 0

  # 批量取数本身失败（例如缺 ImageMagick）：不能当「不支持批量」退回逐行，
  # 那会为每一行重复一次同样的错（通知刷屏）
  if [ "$batch_rc" -ne 0 ]; then
    rm -f "$icons_f"
    return 0
  fi

  if [ -s "$icons_f" ]; then
    _PICK_ICON_FILE="$icons_f"
    _PICK_ICON_OPT=(-I "$icons_f")
  else
    # 命令不支持 `--preview all`（如字体样张要真渲染）：退回逐行 -i，由选择器并行跑
    rm -f "$icons_f"
    printf -v preview '%q ' "${pick_cmd[@]}"
    _PICK_ICON_OPT=(-i "${preview}--preview {}")
  fi
}

# 单选项页：显示当前值，选中就执行 <命令> <选中项>；rofi 下 Esc 退出整个菜单栈，←/TUI Esc 退出本页。
# <命令> 要能响应 --current / --list / --preview <项|all>，切换命令是 <命令> <选中项>。
page_pick() { # <名词> <命令...>
  local what="$1"
  shift
  local -a cmd=("$@")
  # 显式置空：`local x` 只声明不赋值，配 `set -u` 时 `"$x"` 会报未绑定
  local current="" choice=""

  _pick_fetch cmd
  current="$_PICK_CURRENT"

  while true; do
    local rc=0
    choice="$(select_ui \
      -p "当前$what：${current:-无}" \
      -d "$_PICK_ITEMS" \
      -s "$current" \
      "${_PICK_ICON_OPT[@]}")" || rc=$?
    if [ "$rc" -eq "$MENU_EXIT_ALL" ]; then
      rm -f "$_PICK_ICON_FILE"
      exit "$MENU_EXIT_ALL"
    fi
    if [ "$rc" -ne 0 ] || [ -z "$choice" ]; then
      rm -f "$_PICK_ICON_FILE"
      exit 0
    fi
    "${cmd[@]}" "$choice" || continue
    current="$choice"
  done
}

# 子菜单返回此码表示要退出整个菜单栈；中间层原样传播，入口菜单(--root) 捕获后以 0 退出。
MENU_EXIT_ALL=10

menu_loop() {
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

    [ "$last_idx" -ge 0 ] && _list_line_at sel "$items" "$last_idx"

    choice=$(select_ui -p "$prompt" -d "$items" -s "$sel") || rc=$?
    if [ "$rc" -eq "$MENU_EXIT_ALL" ]; then
      [ "$root" -eq 1 ] && exit 0 || exit "$MENU_EXIT_ALL"
    fi
    [ "$rc" -eq 0 ] || return 0
    [ -n "$choice" ] || return 0

    _list_index_of last_idx "$items" "$choice"

    "$handler" "$choice" "$last_idx" || rc=$?
    if [ "$rc" -eq "$MENU_EXIT_ALL" ]; then
      [ "$root" -eq 1 ] && exit 0 || exit "$MENU_EXIT_ALL"
    elif [ "$rc" -ne 0 ]; then
      return "$rc"
    fi
  done
}
