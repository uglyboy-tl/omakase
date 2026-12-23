#!/usr/bin/env bash
# sys/session.sh - sys-session 内部命令：会话能力 + 初始化 / X 重建监听

import core/args log plugin/toggle ui-wallpaper

# shellcheck disable=SC2034  # SESSION_ERROR 由 doctor 与 --watch 读取
SESSION_ERROR=""

sys_session_available() {
  SESSION_ERROR=""
  if ! command -v xprop > /dev/null 2>&1; then
    SESSION_ERROR="会话不可用：需要 xprop（x11-utils）"
    return 1
  fi
}

_session_unit_field() { # <unit> <属性>
  systemctl --user show "$1" -p "$2" --value 2> /dev/null || true
}

sys_session_doctor() {
  local linger unit state result
  if ! command -v xprop > /dev/null 2>&1; then
    printf 'check\tbad\t缺少 xprop（x11-utils）\t安装 x11-utils 或确认 PATH\n'
    return 0
  fi
  linger="$(loginctl show-user "$(id -un)" -p Linger --value 2> /dev/null || printf 'no')"
  for unit in omakase-session.service omakase-session-watch.service; do
    if [ "$unit" = omakase-session-watch.service ] && [ "$linger" != yes ]; then
      printf 'check\tnote\t%s（linger=no，不需要）\t\n' "$unit"
      continue
    fi
    state="$(_session_unit_field "$unit" ActiveState)"
    if [ "$state" = active ]; then
      printf 'check\tok\t%s 正在运行\t\n' "$unit"
      continue
    fi
    result="$(_session_unit_field "$unit" Result)"
    printf 'check\tbad\t%s（%s%s）\t查看：systemctl --user status %s；journalctl --user -u %s\n' \
      "$unit" "${state:-not-found}" "${result:+，上次结果 $result}" "$unit" "$unit"
  done
}

# :0 与 :0.0 都指向 /tmp/.X11-unix/X0；优先用 _x_display 解析出的显示号
_x_socket() { # [display]
  local d="${1:-${_X_DISPLAY:-${DISPLAY:-}}}"
  d="${d#*:}"
  printf '/tmp/.X11-unix/X%s' "${d%%.*}"
}

_x_display() {
  if [ -z "${_X_DISPLAY:-}" ]; then
    _X_DISPLAY="${DISPLAY:-}"
    [ -n "$_X_DISPLAY" ] ||
      _X_DISPLAY="$(systemctl --user show-environment 2> /dev/null | sed -n 's/^DISPLAY=//p')"
  fi
  [ -n "${_X_DISPLAY:-}" ] && [ -S "$(_x_socket "$_X_DISPLAY")" ]
}

_x_inode() { stat -c %i "$(_x_socket)" 2> /dev/null || true; }

_wm_id() { # 用 _X_DISPLAY，和 _x_display 判同一个显示
  xprop -display "${_X_DISPLAY:-${DISPLAY:-}}" -root _NET_SUPPORTING_WM_CHECK 2> /dev/null |
    grep -o '0x[0-9a-f]\+' | head -n 1
}

_wait_ready() { # <秒> [wm]
  local i ticks=$(($1 * 5))
  for ((i = 0; i < ticks; i++)); do
    if _x_display && { [ -z "${2:-}" ] || [ -n "$(_wm_id)" ]; }; then return 0; fi
    sleep 0.2
  done
  return 1
}

_session_init() {
  log.write session "start DISPLAY=${DISPLAY:-} XDG_SESSION_TYPE=${XDG_SESSION_TYPE:-未设置}"

  # 2 = 还没选过风格
  local rc=0
  wallpaper_refresh || rc=$?
  case "$rc" in
    0) log.write session "壁纸：已按时段重设" ;;
    2) log.write session "壁纸：还没选过风格，跳过" ;;
    *) log.write session "壁纸：重设失败（rc=$rc，见 $(log.path wallpaper)）" ;;
  esac

  local settle_rc=0
  plugin_toggle_apply_all settle || settle_rc=$?
  [ "$settle_rc" -eq 0 ] || log.write session "开关 settle 有失败（rc=$settle_rc）"
  log.write session "done"
  return 0
}

# 盯 socket inode：只有 X server 真重建才变，WM 就地重启（bspc wm -r）不会误触发
_restart_session() {
  log.write session-watch "重跑会话初始化"
  systemctl --user restart omakase-session.service >> "$(log.path session-watch)" 2>&1 ||
    log.write session-watch "重跑失败（见上方输出）"
}

_wait_rebuild() { # <inode>
  local inode="$1"
  while [ -n "$inode" ] && [ "$(_x_inode)" = "$inode" ]; do sleep 5; done
}

_session_watch() {
  if ! sys_session_available; then
    printf '%s\n' "${SESSION_ERROR:-sys-session --watch 不可用}" >&2
    return 1
  fi

  local grace inode
  # X 断开后等 5 分钟才认定「已注销」
  grace=$((5 * 60))

  log.write session-watch "watch 启动（pid $$，DISPLAY=${DISPLAY:-未设置}）"
  while :; do
    if ! _wait_ready 60 wm; then
      log.write session-watch "等 X / 窗口管理器超时（60s），重试"
      sleep 2
      continue
    fi
    inode="$(_x_inode)"
    log.write session-watch "已连上 X（inode=$inode，wm=$(_wm_id)）"

    _wait_rebuild "$inode"
    log.write session-watch "X 重建（inode ${inode} 消失）"

    if ! _wait_ready "$grace" wm; then
      log.write session-watch "会话 ${grace}s 内没有恢复（多半已注销），退出"
      exit 0
    fi
    _restart_session
    sleep 1
  done
}

session_cli() {
  args.init "会话初始化：壁纸 → 熄屏策略 → 开关"
  args.add_options "watch" "w" "常驻：X 重建后重跑初始化（unit 用）"
  args.add_options "x-ready" "" "等 X 就绪就退出（unit 的 ExecStartPre 用）"
  args.process "$@"

  if args.has "--x-ready"; then
    _wait_ready 10 || printf 'sys-session: 10 秒内没等到 X，继续\n' >&2
    return 0
  fi
  if args.has "-w" "--watch"; then
    _session_watch
    return
  fi
  _session_init
}
