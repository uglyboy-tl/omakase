#!/usr/bin/env bash
# api/power/api.sh - 电源动作：关机 / 重启 / 睡眠 / 休眠 / 注销 / 锁屏
# 不做确认 —— 确认属于界面（powermenu 会问）。

# 重启进固件设置：systemd 251+ 支持 --firmware-setup（需要 UEFI）；
# legacy BIOS 或老 systemd 上退回到 reboot2bios（装了才用）
power_reboot_bios() {
  if systemctl reboot --firmware-setup 2> /dev/null; then
    return 0
  fi
  command -v reboot2bios > /dev/null 2>&1 && exec reboot2bios
  printf '无法进入固件设置：需要 UEFI + systemd ≥ 251，或安装 reboot2bios\n' >&2
  return 1
}

power_logout() {
  if [ -n "${XDG_SESSION_ID:-}" ] && loginctl terminate-session "$XDG_SESSION_ID" 2> /dev/null; then
    return 0
  fi
  bspc quit 2> /dev/null ||
    {
      printf '无法注销：没有可用的 logind 会话或 bspc\n' >&2; return 1
    }
}

power_run() {
  # OMAKASE_DRY_RUN=1 只打印：测试夹具误触发时不会把机器关掉
  if [ "${OMAKASE_DRY_RUN:-0}" = 1 ]; then
    printf '[dry-run] power %s\n' "$1" >&2
    return 0
  fi
  case "$1" in
    shutdown) systemctl poweroff ;;
    reboot) systemctl reboot ;;
    bios) power_reboot_bios ;;
    suspend) systemctl suspend ;;
    hibernate) systemctl hibernate ;;
    logout) power_logout ;;
    lock) exec omakase ui-screensaver show ;;
    *)
      printf '未知动作: %s\n' "$1" >&2
      return 1
      ;;
  esac
}

power_cli() {
  case "${1:-}" in
    shutdown | poweroff | off) power_run shutdown ;;
    reboot | restart) power_run reboot ;;
    bios | firmware) power_run bios ;;
    suspend | sleep) power_run suspend ;;
    hibernate) power_run hibernate ;;
    logout) power_run logout ;;
    lock) power_run lock ;;
    *)
      printf '用法: omakase power <shutdown|reboot|bios|suspend|hibernate|logout|lock>\n' >&2
      return 1
      ;;
  esac
}
