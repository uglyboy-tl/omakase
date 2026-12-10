#!/usr/bin/env bash
# ui-screensaver.sh - 屏保命令行与常驻入口

import core/args

screensaver_cli() {
  args.init "屏保：show / stop / status（常驻进程用 sys-screensaver）"
  args.add_options "ARG" "动作" "show / stop / status"
  args.process "$@"
  # shellcheck disable=SC2155 # nameref 拆两句会变成给目标赋值
  declare -n pos=$(args.args)
  case "${pos[0]:-}" in
    show | stop | status) ;;
    '')
      printf 'omakase ui-screensaver: 缺少动作（show / stop / status）\n' >&2
      return 1
      ;;
    daemon)
      printf 'omakase ui-screensaver: daemon 是常驻进程，用 omakase sys-screensaver（由 unit 管）\n' >&2
      return 1
      ;;
    *)
      printf 'omakase ui-screensaver: 未知动作 %s（show / stop / status）\n' "${pos[0]}" >&2
      return 1
      ;;
  esac
  exec "$OMAKASE_HOME/services/sys-screensaver/idle-screensaver.sh" "${pos[0]}"
}

screensaver_daemon() { # omakase sys-screensaver（unit 用）
  args.init "屏保常驻进程（由 systemd unit 拉起）"
  args.process "$@"
  exec "$OMAKASE_HOME/services/sys-screensaver/idle-screensaver.sh" daemon
}
