#!/usr/bin/env bash
# sys/notify.sh - 系统通知后端：普通通知 + 带数值的指示条（没有 CLI）
# 公开入口 notify 的 CLI 在 api/notify.sh。

# 系统通知后端底层客户端与 OSD 后端选择（没有 CLI；功能包装 notify/notify_error 在 api/notify）

import core/console
import config/engine
import sys/protocol

# notify-send 客户端：有图形会话且有命令才发，成功返回 0（SELECTOR_UI 只描述选择界面，不代表会话）
sys_notify_send() {
  [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] || return 1
  command -v notify-send > /dev/null 2>&1 || return 1
  notify-send "$@"
}

OSD_BACKEND_CANDIDATES=(notify-send dunst)

# osd_backend 的可用性只在这里定义，resolve/doctor 共用
_sys_notify_backend_available() { # <具体后端>
  case "${1:-}" in
    notify-send) command -v notify-send > /dev/null 2>&1 ;;
    dunst) command -v dunstify > /dev/null 2>&1 ;;
    *) return 1 ;;
  esac
}

sys_notify_backend() { # resolve [--choices] [value] | doctor
  case "${1:-}" in
    resolve)
      if [ "${2:-}" = --choices ]; then
        sys_backend_choices_emit _sys_notify_backend_available "${OSD_BACKEND_CANDIDATES[@]}"
        return 0
      fi
      sys_backend_resolve_checked osd_backend _sys_notify_backend_available "${2:-auto}" "${OSD_BACKEND_CANDIDATES[@]}" || return 1
      printf '%s\n' "$_SYS_BACKEND_RESOLVED"
      ;;
    doctor)
      printf 'dep\tsys/notify\tbad\tcmd:notify-send\t桌面通知（libnotify）\n'
      printf 'dep\tsys/notify\tnote\tcmd:dunstify\t指示条（dunst）\n'
      sys_backend_doctor_check osd_backend _sys_notify_backend_available "${OSD_BACKEND_CANDIDATES[@]}"
      ;;
    *)
      printf 'sys/notify: 未知协议动作：%s\n' "${1:-}" >&2
      return 1
      ;;
  esac
}

# 指示条停留时长：纯观感参数，不是用户配置
OSD_TIMEOUT_MS=1500

# dunstify 客户端：只有指示条用得上（进度条 + 原位替换）；不可用时返回 1，由调用方退回 notify-send
_sys_notify_dunstify_osd() { # <0-100> <文本>
  local cmd=dunstify
  command -v "$cmd" > /dev/null 2>&1 || return 1
  pgrep -x dunst > /dev/null 2>&1 || return 1
  "$cmd" -r 2593 -t "$OSD_TIMEOUT_MS" "$2" -h "int:value:$1"
}

sys_notify_osd() { # <0-100> <文本>；数值非法时报错并返回 1
  local value="$1" text="$2" backend
  [[ $value =~ ^(100|[0-9]{1,2})$ ]] || {
    console.stderr "omakase notify: --osd 的值必须是 0-100 的整数"
    return 1
  }

  omakase_conf_var backend osd_backend auto
  sys_backend_resolve_select _sys_notify_backend_available "$backend" "${OSD_BACKEND_CANDIDATES[@]}" || _SYS_BACKEND_RESOLVED=notify-send
  # 能走 dunstify 就走（发完即返回），走不了统一落 notify-send；指示条发不出去不算错
  [ "$_SYS_BACKEND_RESOLVED" = dunst ] && _sys_notify_dunstify_osd "$value" "$text" && return 0
  sys_notify_send -t "$OSD_TIMEOUT_MS" "$text" -h "int:value:$value" || true
}
