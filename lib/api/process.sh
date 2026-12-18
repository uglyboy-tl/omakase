#!/usr/bin/env bash
# api/process.sh - 后台进程启停：按进程名或完整命令行匹配
# 入口：omakase process start|stop [--settle] [--match <regex>] -- <命令> [参数...]

source "${BASH_SOURCE[0]%/*}/../core/import.sh"
import core/args

declare -ga _PROCESS_PIDS=()
declare -ga _PROCESS_CMD=()
declare -g _PROCESS_MODE="" _PROCESS_PATTERN="" _PROCESS_LABEL="" _PROCESS_SETTLE=0 _PROCESS_TMP=""

_process_cleanup() {
  [ -z "$_PROCESS_TMP" ] || rm -f "$_PROCESS_TMP"
}
trap _process_cleanup EXIT

# 匹配结果进 _PROCESS_PIDS；排除当前进程与父进程（--match 的正则常出现在本命令参数里）
# 用临时文件接 pgrep：命令替换/进程替换会多出一个 argv 相同的 bash 子 shell，被 -f 误匹配成自己
_process_collect() {
  local pid rc=0
  local -a raw=()
  [ -n "$_PROCESS_TMP" ] || _PROCESS_TMP="$(mktemp "${TMPDIR:-/tmp}/omakase-process.XXXXXX")"
  if [ "$_PROCESS_MODE" = full ]; then
    pgrep -f -- "$_PROCESS_PATTERN" > "$_PROCESS_TMP" || rc=$?
  else
    pgrep -x -- "$_PROCESS_PATTERN" > "$_PROCESS_TMP" || rc=$?
  fi
  case "$rc" in
    0 | 1) ;;
    *)
      # rc=2 是正则/参数等执行错误，不能当作「未匹配」处理
      printf 'omakase process: pgrep 失败（rc=%s，模式：%s）\n' "$rc" "$_PROCESS_PATTERN" >&2
      return 1
      ;;
  esac
  mapfile -t raw < "$_PROCESS_TMP"
  _PROCESS_PIDS=()
  for pid in "${raw[@]}"; do
    [ -n "$pid" ] || continue
    [ "$pid" = "$$" ] && continue
    [ "$pid" = "$PPID" ] && continue
    _PROCESS_PIDS+=("$pid")
  done
}

_process_running() { [ "${#_PROCESS_PIDS[@]}" -gt 0 ]; }

_process_signal() { # <SIG>
  _process_collect || return 1
  _process_running || return 0
  kill "-$1" "${_PROCESS_PIDS[@]}" 2> /dev/null || true
}

_process_start() {
  local tries=3 i child
  _process_collect || return 1
  _process_running && return 0
  setsid "${_PROCESS_CMD[@]}" > /dev/null 2>&1 < /dev/null &
  child=$!
  [ "$_PROCESS_SETTLE" = 1 ] && tries=15
  for ((i = 0; i < tries; i++)); do
    sleep 0.2
    _process_collect || return 1
    _process_running && return 0
  done
  kill "$child" 2> /dev/null || true
  printf '启动 %s 失败\n' "$_PROCESS_LABEL" >&2
  return 1
}

_process_stop() {
  local tries=3 i
  _process_collect || return 1
  _process_running || return 0
  _process_signal TERM || return 1
  [ "$_PROCESS_SETTLE" = 1 ] && tries=15
  for ((i = 0; i < tries; i++)); do
    sleep 0.2
    _process_collect || return 1
    _process_running || return 0
  done
  _process_signal KILL || return 1
  sleep 0.2
  _process_collect || return 1
  if _process_running; then
    printf '无法停止 %s：进程仍在运行（可能被 AppArmor 等策略拦了信号）\n' "$_PROCESS_LABEL" >&2
    return 1
  fi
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
    printf 'omakase process: 需要 -- <命令> [参数...]\n' >&2
    return 1
  fi
  _PROCESS_CMD=("${pos[@]}")
  _PROCESS_LABEL="${pos[0]##*/}"
  [ -n "$_PROCESS_LABEL" ] || _PROCESS_LABEL="${pos[0]}"
  if [ -n "$match" ]; then
    _PROCESS_MODE=full
    _PROCESS_PATTERN="$match"
  else
    _PROCESS_MODE=exact
    # Linux comm 最长 15 字节：更长的命令名用 -x 永远匹配不到，截断到内核实际保存的名字
    _PROCESS_PATTERN="${_PROCESS_LABEL:0:15}"
  fi
  if args.has "--settle"; then _PROCESS_SETTLE=1; else _PROCESS_SETTLE=0; fi

  case "${_ARGS_CURRENT_SUBCOMMAND:-}" in
    start) _process_start ;;
    stop) _process_stop ;;
    *) return 1 ;;
  esac
}

_register() {
  args.name "omakase process"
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
