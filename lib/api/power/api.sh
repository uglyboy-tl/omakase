#!/usr/bin/env bash
# api/power/api.sh - 电源动作：关机 / 重启 / 睡眠 / 休眠 / 注销 / 锁屏 / 屏保
# 独立入口（`omakase power <动作>`）：动作就是子命令，自带帮助。
# 不做确认 —— 确认属于界面（powermenu 会问）。

# import.sh 自带重入保护：同进程里已加载就直接返回，子进程里重新装
source "${BASH_SOURCE[0]%/*}/../../core/import.sh"
import core/args config/engine api/power/logout sys/protocol plugin/alias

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
  import api/power/screensaver
  local locker resolved
  omakase_conf_var locker locker_backend auto
  resolved="$(sys_protocol_call screensaver resolve "$locker" 2> /dev/null)" || return 0
  [ "$resolved" != none ] || return 0
  if power_screensaver_action lock > /dev/null 2>&1; then
    sleep 0.3
  fi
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
    logout) power_logout ;;
    lock)
      import api/power/screensaver
      power_screensaver --lock
      ;;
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
  args.add_subcommand logout "注销：logind 停掉整个 session scope" _power_action
  args.add_subcommand lock "锁屏：交给屏保服务的 Lock（认证由 locker_backend 决定）" _power_action
  args.add_subcommand_from api/power/screensaver screensaver "屏保：统一管理——启动 / 停止 / 锁屏 / 状态 / 抑制（xscreensaver 或 D-Bus 提供方）" power_screensaver
}

main() {
  plugin_alias_exec power "$@" && return 0
  _register
  args.process "$@" # 命中子命令即 exit
  args.show_help >&2
  return 1
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  set -euo pipefail
  main "$@"
fi
