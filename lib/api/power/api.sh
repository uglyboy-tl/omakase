#!/usr/bin/env bash
# api/power/api.sh - 电源动作：关机 / 重启 / 睡眠 / 休眠 / 注销 / 锁屏 / 屏保
# 独立入口（`omakase power <动作>`）：动作就是子命令，自带帮助。
# 不做确认 —— 确认属于界面（powermenu 会问）。

# import.sh 自带重入保护：同进程里已加载就直接返回，子进程里重新装
source "${BASH_SOURCE[0]%/*}/../../core/import.sh"
import core/args api/power/logout api/power/screensaver plugin/alias

# 重启进固件设置：systemd 251+ 支持 --firmware-setup（需要 UEFI）；
# legacy BIOS 或老 systemd 上退回到 reboot2bios（装了才用）
_power_reboot_bios() {
  if systemctl reboot --firmware-setup 2> /dev/null; then
    return 0
  fi
  command -v reboot2bios > /dev/null 2>&1 && exec reboot2bios
  printf '无法进入固件设置：需要 UEFI + systemd ≥ 251，或安装 reboot2bios\n' >&2
  return 1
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
    suspend) systemctl suspend ;;
    hibernate) systemctl hibernate ;;
    logout) power_logout ;;
    lock) power_screensaver --lock ;;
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
  args.add_subcommand lock "锁屏：交给屏保服务的 Lock（认证由 locker_command 决定）" _power_action
  args.add_subcommand screensaver "屏保：--start | --lock | --stop | --status（走 org.freedesktop.ScreenSaver）" power_screensaver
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
