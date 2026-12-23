#!/usr/bin/env bash
# shellcheck disable=SC2034  # 结果变量由 API 与 doctor 读取
# sys/logout.sh - 注销：走 org.freedesktop.login1（logind），跨桌面通用。
# terminate-session 停掉整个 session scope：WM、状态栏与本进程一起结束，DM 回到登录界面。

LOGOUT_ERROR=""

sys_logout_available() {
  LOGOUT_ERROR=""
  if ! command -v loginctl > /dev/null 2>&1; then
    LOGOUT_ERROR="注销不可用：缺少 loginctl（systemd/logind）"
    return 1
  fi
  if [ -z "${XDG_SESSION_ID:-}" ]; then
    LOGOUT_ERROR="注销不可用：缺少 XDG_SESSION_ID"
    return 1
  fi
}

sys_logout_doctor() {
  local session="${XDG_SESSION_ID:-}" info key value state="" active="" class="" type=""
  if ! command -v loginctl > /dev/null 2>&1; then
    printf 'check\tbad\t缺少 loginctl（systemd/logind）\t安装 systemd/logind 或确认 PATH\n'
    return 0
  fi
  if [ -z "$session" ]; then
    printf 'check\tnote\t无法确定当前登录会话（XDG_SESSION_ID 为空）\t在图形会话环境中运行 doctor\n'
    return 0
  fi
  if ! info="$(loginctl show-session "$session" -p Id -p State -p Active -p Class -p Type 2> /dev/null)"; then
    printf 'check\tnote\tloginctl 读不到会话 %s\t确认 logind 与会话 ID\n' "$session"
    return 0
  fi
  while IFS='=' read -r key value; do
    case "$key" in
      State) state="$value" ;;
      Active) active="$value" ;;
      Class) class="$value" ;;
      Type) type="$value" ;;
    esac
  done <<< "$info"
  if [ "$state" = closing ]; then
    printf 'check\tnote\t会话 %s 正在关闭（State=closing）\t等会话退出或重新登录\n' "$session"
    return 0
  fi
  if [ "$active" = no ]; then
    printf 'check\tnote\t会话 %s 当前非活动状态（Active=no，%s/%s）\t确认当前图形会话\n' \
      "$session" "${class:-?}" "${type:-?}"
    return 0
  fi
  printf 'check\tok\t注销可用（会话 %s：%s/%s/%s）\t\n' \
    "$session" "${state:-?}" "${active:-?}" "${type:-?}"
}

sys_logout_run() {
  local err
  sys_logout_available || return 1
  if ! err="$(loginctl terminate-session "${XDG_SESSION_ID:-}" 2>&1)"; then
    LOGOUT_ERROR="${err:-注销失败：loginctl terminate-session 执行失败}"
    return 1
  fi
}
