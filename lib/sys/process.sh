#!/usr/bin/env bash
# sys/process.sh - 后台进程启停：按进程名或完整命令行匹配（系统能力 + sys-process CLI）

source "${BASH_SOURCE[0]%/*}/../core/import.sh"
import core/args

PROCESS_ERROR=""
declare -ga _PROCESS_PIDS=()

sys_process_available() {
  PROCESS_ERROR=""
  if ! command -v pgrep > /dev/null 2>&1; then
    PROCESS_ERROR="缺少 pgrep（procps）"
    return 1
  fi
  if ! command -v setsid > /dev/null 2>&1; then
    PROCESS_ERROR="缺少 setsid（util-linux）"
    return 1
  fi
}

sys_process_doctor() {
  if sys_process_available; then
    printf 'check\tok\t进程管理工具可用（pgrep + setsid）\t\n'
  else
    printf 'check\tbad\t%s\t安装 procps / util-linux 或检查 PATH\n' "$PROCESS_ERROR"
  fi
}

# 匹配结果进 _PROCESS_PIDS；排除当前进程与父进程（--match 的正则常出现在本命令参数里）
# 用临时文件接 pgrep：命令替换/进程替换会多出一个 argv 相同的 bash 子 shell，被 -f 误匹配成自己
_process_collect() { # <full|exact> <pattern> <tmp>
  local mode="$1" pattern="$2" tmp="$3" pid rc=0
  local -a raw=()
  if [ "$mode" = full ]; then
    pgrep -f -- "$pattern" > "$tmp" || rc=$?
  else
    pgrep -x -- "$pattern" > "$tmp" || rc=$?
  fi
  case "$rc" in
    0 | 1) ;;
    *)
      # rc=2 是正则/参数等执行错误，不能当作「未匹配」处理
      PROCESS_ERROR="pgrep 失败（rc=$rc，模式：$pattern）"
      return 1
      ;;
  esac
  mapfile -t raw < "$tmp"
  _PROCESS_PIDS=()
  for pid in "${raw[@]}"; do
    [ -n "$pid" ] || continue
    [ "$pid" = "$$" ] && continue
    [ "$pid" = "$PPID" ] && continue
    _PROCESS_PIDS+=("$pid")
  done
}

_process_running() { [ "${#_PROCESS_PIDS[@]}" -gt 0 ]; }

_process_signal() { # <SIG> <full|exact> <pattern> <tmp>
  _process_collect "$2" "$3" "$4" || return 1
  _process_running || return 0
  kill "-$1" "${_PROCESS_PIDS[@]}" 2> /dev/null || true
}

sys_process_start() { # <full|exact> <pattern> <settle 0|1> <label> <命令...>
  local mode="$1" pattern="$2" settle="$3" label="$4"
  shift 4
  PROCESS_ERROR=""
  sys_process_available || return 1
  local tries=3 i child tmp
  tmp="$(mktemp "${TMPDIR:-/tmp}/omakase-process.XXXXXX")"
  _process_collect "$mode" "$pattern" "$tmp" || {
    rm -f "$tmp"
    return 1
  }
  if _process_running; then
    rm -f "$tmp"
    return 0
  fi
  setsid "$@" > /dev/null 2>&1 < /dev/null &
  child=$!
  [ "$settle" = 1 ] && tries=15
  for ((i = 0; i < tries; i++)); do
    sleep 0.2
    _process_collect "$mode" "$pattern" "$tmp" || {
      rm -f "$tmp"
      return 1
    }
    if _process_running; then
      rm -f "$tmp"
      return 0
    fi
  done
  kill "$child" 2> /dev/null || true
  rm -f "$tmp"
  PROCESS_ERROR="启动 $label 失败"
  return 1
}

sys_process_stop() { # <full|exact> <pattern> <settle 0|1> <label>
  local mode="$1" pattern="$2" settle="$3" label="$4" tries=3 i tmp
  PROCESS_ERROR=""
  sys_process_available || return 1
  tmp="$(mktemp "${TMPDIR:-/tmp}/omakase-process.XXXXXX")"
  _process_collect "$mode" "$pattern" "$tmp" || {
    rm -f "$tmp"
    return 1
  }
  if ! _process_running; then
    rm -f "$tmp"
    return 0
  fi
  _process_signal TERM "$mode" "$pattern" "$tmp" || {
    rm -f "$tmp"
    return 1
  }
  [ "$settle" = 1 ] && tries=15
  for ((i = 0; i < tries; i++)); do
    sleep 0.2
    _process_collect "$mode" "$pattern" "$tmp" || {
      rm -f "$tmp"
      return 1
    }
    if ! _process_running; then
      rm -f "$tmp"
      return 0
    fi
  done
  _process_signal KILL "$mode" "$pattern" "$tmp" || {
    rm -f "$tmp"
    return 1
  }
  sleep 0.2
  _process_collect "$mode" "$pattern" "$tmp" || {
    rm -f "$tmp"
    return 1
  }
  if _process_running; then
    rm -f "$tmp"
    PROCESS_ERROR="无法停止 $label：进程仍在运行（可能被 AppArmor 等策略拦了信号）"
    return 1
  fi
  rm -f "$tmp"
}

_process_action() {
  args.init
  args.add_options "settle" "" "启动/停止时多等一会（登录重放时用）"
  args.add_options "match" "" "按完整命令行正则匹配（默认按命令名精确匹配）" "VALUE"
  args.add_options "ARG" "命令" "要启动/停止的命令；用 -- 与选项分隔"
  args.process "$@"

  local _args_name match=""
  args.args _args_name
  declare -n pos="$_args_name"
  args.get.into match "--match" || true

  if [ "${#pos[@]}" -eq 0 ]; then
    printf 'omakase sys-process: 需要 -- <命令> [参数...]\n' >&2
    return 1
  fi
  local label="${pos[0]##*/}"
  [ -n "$label" ] || label="${pos[0]}"
  local mode pattern settle=0
  if [ -n "$match" ]; then
    mode=full
    pattern="$match"
  else
    mode=exact
    # Linux comm 最长 15 字节：更长的命令名用 -x 永远匹配不到，截断到内核实际保存的名字
    pattern="${label:0:15}"
  fi
  args.has "--settle" && settle=1

  case "${_ARGS_CURRENT_SUBCOMMAND:-}" in
    start) sys_process_start "$mode" "$pattern" "$settle" "$label" "${pos[@]}" ;;
    stop) sys_process_stop "$mode" "$pattern" "$settle" "$label" ;;
    *) return 1 ;;
  esac || {
    printf 'omakase sys-process: %s\n' "${PROCESS_ERROR:-执行失败}" >&2
    return 1
  }
}

_register() {
  args.name "omakase sys-process"
  args.init "启停后台进程：start / stop（按名称或完整命令行正则匹配）"
  args.add_subcommand start "启动后台进程（已在运行则成功）" _process_action
  args.add_subcommand stop "停止后台进程（没在运行则成功）" _process_action
}

main() {
  _register
  args.process "$@"
  args.show_help >&2
  return 1
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  set -euo pipefail
  main "$@"
fi
