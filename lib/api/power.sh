#!/usr/bin/env bash
# api/power.sh - 电源动作：关机 / 重启 / 睡眠 / 休眠 / 注销 / 锁屏 / 屏保
# 独立入口（`omakase power <动作>`）：动作就是子命令，自带帮助。
# 不做确认 —— 确认属于界面（powermenu 会问）。

source "${BASH_SOURCE[0]%/*}/../core/import.sh"
import core/args core/path config/engine sys/logout sys/locker sys/screensaver plugin/alias

# 重启进固件设置：systemd 251+ 的 --firmware-setup（需要 UEFI）
_power_reboot_bios() {
  systemctl reboot --firmware-setup || {
    printf '无法进入固件设置：需要 UEFI + systemd ≥ 251\n' >&2
    return 1
  }
}

# sleep 前先锁屏：后端解析到具体锁屏器才值得锁（none 或没有可用锁屏器时只会出无认证遮罩）；
# 锁定失败不阻止睡眠，服务端另有 logind PrepareForSleep 监听兜底其他睡眠触发
_power_lock_before_sleep() {
  local locker
  omakase_conf_var locker locker_backend auto
  sys_locker_backend_resolve "$locker" || return 0
  [ "$REPLY" != none ] || return 0
  if power_screensaver_action lock > /dev/null 2>&1; then
    sleep 0.3
  fi
}

# 屏保动作包装：sys 能力只写 REPLY / SCREENSAVER_ERROR，CLI/调用方在这里输出
power_screensaver_action() { # <start|lock|stop|status|inhibit|uninhibit> [cookie]
  local action="${1:-}" cookie="${2:-}" rc=0
  case "$action" in
    start) sys_screensaver_backend_start ;;
    lock) sys_screensaver_backend_lock ;;
    stop) sys_screensaver_backend_stop ;;
    status) sys_screensaver_backend_status ;;
    inhibit) sys_screensaver_backend_inhibit ;;
    uninhibit) sys_screensaver_backend_uninhibit "$cookie" ;;
    *)
      SCREENSAVER_ERROR="未知的屏保动作：$action"
      printf '%s\n' "$SCREENSAVER_ERROR" >&2
      return 1
      ;;
  esac || rc=$?
  if [ "$rc" != 0 ]; then
    [ -z "${SCREENSAVER_ERROR:-}" ] || printf '%s\n' "$SCREENSAVER_ERROR" >&2
    return 1
  fi
  case "$action" in
    status | inhibit) [ -z "${REPLY:-}" ] || printf '%s\n' "$REPLY" ;;
  esac
}

_SS_STAY_AWAKE_STATE=""
_SS_STAY_AWAKE_COOKIE=""
_ss_stay_awake_paths() {
  path.state_dir _SS_STATE_DIR
  _SS_STAY_AWAKE_STATE="$_SS_STATE_DIR/stay-awake"
  _SS_STAY_AWAKE_COOKIE="${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}/omakase-stay-awake.cookie"
}

# 屏幕常亮：状态与 cookie 由核心持有；插件只负责把开关动作转给这里。
# 插件开关的 .toggle 归 plugin toggle 引擎维护；直接调本命令不回写它，下次登录重放仍以开关状态为准。
_ss_stay_awake_release() {
  _ss_stay_awake_paths
  [ -f "$_SS_STAY_AWAKE_COOKIE" ] || return 0
  local cookie=""
  IFS= read -r cookie < "$_SS_STAY_AWAKE_COOKIE" || true
  [ -n "$cookie" ] || {
    rm -f "$_SS_STAY_AWAKE_COOKIE"
    return 0
  }
  # 提供方不在了也就算无抑制可解；其他失败保留 cookie 与错误输出供下次重试
  power_screensaver_action uninhibit "$cookie" || return 1
  rm -f "$_SS_STAY_AWAKE_COOKIE"
}

_ss_stay_awake_acquire() { # [settle] [keep-old]
  local settle="${1:-}" keep_old="${2:-}" tries=1 i out last=""
  [ -n "$settle" ] && tries=15
  _ss_stay_awake_paths
  [ "$keep_old" = 1 ] || _ss_stay_awake_release || return 1
  for ((i = 0; i < tries; i++)); do
    if out="$(power_screensaver_action inhibit 2>&1)" && [ -n "$out" ]; then
      local tmp
      tmp="$(mktemp "${_SS_STAY_AWAKE_COOKIE}.XXXXXX")" || return 1
      if printf '%s\n' "$out" > "$tmp" && mv -f "$tmp" "$_SS_STAY_AWAKE_COOKIE"; then
        return 0
      fi
      rm -f "$tmp"
      return 1
    fi
    last="$out"
    [ "$i" -lt $((tries - 1)) ] && sleep 0.2
  done
  printf '%s\n' "${last:-无法抑制屏保}" >&2
  return 1
}

_ss_stay_awake_set_state() { # <on|off>
  _ss_stay_awake_paths
  if [ "$1" = off ]; then
    rm -f "$_SS_STAY_AWAKE_STATE"
    return 0
  fi
  mkdir -p "${_SS_STAY_AWAKE_STATE%/*}" || return 1
  local tmp
  tmp="$(mktemp "${_SS_STAY_AWAKE_STATE}.XXXXXX")" || return 1
  if printf '1\n' > "$tmp" && mv -f "$tmp" "$_SS_STAY_AWAKE_STATE"; then
    return 0
  fi
  rm -f "$tmp"
  return 1
}

_ss_stay_awake() { # <on|off|restore> [settle]
  local settle="${2:-}"
  case "$1" in
    on)
      _ss_stay_awake_acquire "$settle" || return 1
      if ! _ss_stay_awake_set_state on; then
        _ss_stay_awake_release || true
        return 1
      fi
      ;;
    off)
      _ss_stay_awake_release || return 1
      _ss_stay_awake_set_state off
      ;;
    restore)
      _ss_stay_awake_paths
      # 旧服务进程的 cookie 随进程失效，不能拿去 UnInhibit 新实例（cookie 从 1 重新计数）
      rm -f "$_SS_STAY_AWAKE_COOKIE"
      local desired=""
      [ -f "$_SS_STAY_AWAKE_STATE" ] && IFS= read -r desired < "$_SS_STAY_AWAKE_STATE" || true
      if [ "$desired" = 1 ]; then
        _ss_stay_awake_acquire settle keep-old
      fi
      ;;
    *)
      printf '未知的屏幕常亮动作：%s（可选：on off restore）\n' "$1" >&2
      return 1
      ;;
  esac
}

power_screensaver() {
  args.init "屏保：--start | --lock | --stop | --status | --inhibit | --uninhibit | --stay-awake <on|off|restore>（xscreensaver 或 D-Bus 名单里的提供方）"
  args.add_options "start" "" "显示屏保"
  args.add_options "lock" "" "锁定"
  args.add_options "stop" "" "收起"
  args.add_options "status" "" "读状态"
  args.add_options "inhibit" "" "抑制屏保（打印 cookie）"
  args.add_options "uninhibit" "" "释放 --inhibit 拿到的 cookie" "COOKIE"
  args.add_options "stay-awake" "" "屏幕常亮持久状态：on / off / restore（服务重启后按记录恢复）" "ACTION"
  args.add_options "settle" "" "与 --stay-awake on 合用：重试等待屏保服务就绪"
  args.add_options "needed" "" "unit 用：系统上还没有屏保服务时返回 0"
  args.process "$@"

  # 「轮到我们了吗」的唯一判据：unit 的 ExecCondition 与服务启动都问这里
  if args.has "--needed"; then
    ! sys_screensaver_backend_available
    return
  fi
  if args.has "--stay-awake"; then
    local stay_mode="" stay_settle=""
    args.get.into stay_mode "--stay-awake"
    args.has "--settle" && stay_settle=settle
    _ss_stay_awake "$stay_mode" "$stay_settle"
    return
  fi

  local action="" cookie=""
  args.has "--start" && action=start
  args.has "--lock" && action=lock
  args.has "--stop" && action=stop
  args.has "--status" && action=status
  args.has "--inhibit" && action=inhibit
  if args.has "--uninhibit"; then
    action=uninhibit
    args.get.into cookie "--uninhibit"
  fi
  [ -n "$action" ] || {
    args.show_help >&2
    return 1
  }

  power_screensaver_action "$action" "$cookie"
}

# 单参数动作的统一入口：参数交给 args（不收位置参数、-h 与 --dry-run 由它处理），
# 再按当前子命令执行
_power_action() {
  args.init
  args.add_options "dry-run" "" "只打印要做什么，不动手"
  args.process "$@"

  if [ "${OMAKASE_DRY_RUN:-0}" = 1 ] || args.has "--dry-run"; then
    printf '[dry-run] power %s\n' "${_ARGS_CURRENT_SUBCOMMAND:-}" >&2
    return 0
  fi

  case "${_ARGS_CURRENT_SUBCOMMAND:-}" in
    shutdown) systemctl poweroff ;;
    reboot) systemctl reboot ;;
    bios) _power_reboot_bios ;;
    suspend)
      _power_lock_before_sleep
      systemctl suspend
      ;;
    hibernate)
      _power_lock_before_sleep
      systemctl hibernate
      ;;
    logout)
      if ! sys_logout_available; then
        printf '%s\n' "${LOGOUT_ERROR:-注销不可用}" >&2
        return 1
      fi
      sys_logout_run || {
        printf '%s\n' "${LOGOUT_ERROR:-注销失败}" >&2
        return 1
      }
      ;;
    lock) power_screensaver_action lock ;;
  esac
}

_register() {
  args.name "omakase power"
  args.init "电源：关机 / 重启 / 进固件 / 睡眠 / 休眠 / 注销 / 锁屏 / 屏保"
  args.add_subcommand shutdown "关机" _power_action
  args.add_subcommand reboot "重启" _power_action
  args.add_subcommand bios "重启进固件设置，UEFI + systemd ≥ 251" _power_action
  args.add_subcommand suspend "睡眠" _power_action
  args.add_subcommand hibernate "休眠" _power_action
  args.add_subcommand logout "注销：走 logind 停掉整个 session scope" _power_action
  args.add_subcommand lock "锁屏：交给屏保服务的 Lock（认证由 locker_backend 决定）" _power_action
  args.add_subcommand screensaver "屏保：统一管理——启动 / 停止 / 锁屏 / 状态 / 抑制（xscreensaver 或 D-Bus 提供方）" power_screensaver
}

main() {
  plugin_alias_exec power "$@" && return 0
  _register
  args.process "$@" # 命中子命令即 exit
  args.show_help >&2
  return 1
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  set -uo pipefail
  main "$@"
fi
