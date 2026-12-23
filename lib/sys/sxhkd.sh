#!/usr/bin/env bash
# shellcheck disable=SC2034  # SXHKD_ERROR 由调用方读取
# sys/sxhkd.sh - sxhkd：配置发现（唯一来源）+ 守护进程入口

import core/args core/path log

# 覆盖顺序：SXHKD_CONF_DIR > SXHKD_DIR（旧名）> $XDG_CONFIG_HOME/sxhkd
SXHKD_CONF_DIR="${SXHKD_CONF_DIR:-${SXHKD_DIR:-$XDG_CONFIG_HOME/sxhkd}}"
SXHKD_ERROR=""

# 按 sxhkd 的加载顺序打印绝对路径：sxhkdrc -> conf.d/*.sxhkd -> *.conf
# 同时填充 SXHKD_CONF_FILES，同进程取值可写 `sys_sxhkd_conf_files > /dev/null` 后读数组（不 fork）
declare -ga SXHKD_CONF_FILES=()
sys_sxhkd_conf_files() {
  SXHKD_CONF_FILES=()
  local f
  for f in "$SXHKD_CONF_DIR/sxhkdrc" "$SXHKD_CONF_DIR"/conf.d/*.sxhkd "$SXHKD_CONF_DIR"/*.conf; do
    [ -f "$f" ] && {
      SXHKD_CONF_FILES+=("$f")
      printf '%s\n' "$f"
    }
  done
  return 0
}

sys_sxhkd_available() {
  SXHKD_ERROR=""
  command -v sxhkd > /dev/null 2>&1 || {
    SXHKD_ERROR="sxhkd 未安装，请用你的包管理器装上"
    return 1
  }
}

sys_sxhkd_doctor() {
  local count
  if ! command -v sxhkd > /dev/null 2>&1; then
    printf 'check\tbad\t缺少 sxhkd 命令\t安装 sxhkd\n'
    return 0
  fi
  sys_sxhkd_conf_files > /dev/null
  count="${#SXHKD_CONF_FILES[@]}"
  if [ "$count" -eq 0 ]; then
    printf 'check\tbad\tsxhkd：%s 下没有任何配置\t摆一份 sxhkdrc 到 %s，或运行 omakase-setup 装默认配置\n' \
      "$SXHKD_CONF_DIR" "$SXHKD_CONF_DIR"
    return 0
  fi
  printf 'check\tok\tsxhkd：加载 %s 个配置\t\n' "$count"
}

sys_sxhkd_restart() {
  systemctl --user restart omakase-sxhkd.service
}

# unit 拉起时 journal 收不到终端输出，所以既写日志也写 stderr（见 lib/log.sh）
_sxhkd_log() {
  log.write sxhkd "$*"
  printf '%s\n' "$*" >&2
}

# 外部起的 sxhkd（bspwmrc、别人的重载键）只加载 sxhkdrc、不带 conf.d 片段，
# 先起来就会让框架键位失效且无法自愈 —— 拿到锁后把它接管掉
_sxhkd_takeover() {
  pgrep -x sxhkd > /dev/null || return 0
  _sxhkd_log "接管已有实例 -> $(pgrep -ax sxhkd | tr '\n' ' ')"
  pkill -x sxhkd 2> /dev/null || true
  local i
  for ((i = 0; i < 20; i++)); do
    pgrep -x sxhkd > /dev/null || return 0
    sleep 0.1
  done
  pkill -9 -x sxhkd 2> /dev/null || true
}

sys_sxhkd_run() { # <replace 0|1>：前台运行守护进程（unit 或 sys-sxhkd 调用）
  local replace="${1:-0}" lock fd
  SXHKD_ERROR=""
  sys_sxhkd_available || return 1

  # 用锁把「接管 → exec」串成一段：exec 前释放，否则自己活着会挡住下一次启动
  lock="${XDG_RUNTIME_DIR:-/tmp}/omakase-sxhkd-$(id -u).lock"
  exec {fd}> "$lock"
  if ! flock -w 5 "$fd"; then
    SXHKD_ERROR="等待启动锁超时（$lock）"
    return 1
  fi

  # --replace（unit 用）连 systemd 自己的实例也清；手动运行时只接管外部起来的实例
  # （systemd 模式下互杀会打死刚被拉起、正持有这个 unit 的自己，造成 restart 循环）
  if [ "$replace" = 1 ] || [ -z "${INVOCATION_ID:-}" ]; then
    _sxhkd_takeover
  fi

  local -a files=()
  mapfile -t files < <(sys_sxhkd_conf_files)
  if [ "${#files[@]}" -eq 0 ]; then
    SXHKD_ERROR="没找到 $SXHKD_CONF_DIR 下的配置（sxhkdrc 或 conf.d/*.sxhkd）"
    return 1
  fi

  flock -u "$fd"
  exec {fd}>&-

  # systemd 模式下不清理别人，但要说一声：两份 sxhkd 会抢同一批键
  if [ -n "${INVOCATION_ID:-}" ] && pgrep -x sxhkd > /dev/null; then
    _sxhkd_log "systemd 模式：另有 sxhkd 实例在跑（$(pgrep -ax sxhkd | tr '\n' ' ')），请手动清理"
  fi

  exec sxhkd -c "${files[0]}" "${files[@]:1}"
}

sxhkd_daemon() {
  args.init "快捷键守护进程（前台运行，由 systemd unit 拉起；--restart 重载 unit）"
  args.add_options "replace" "" "先清掉已有的 sxhkd 实例再启动（unit 用）"
  args.add_options "restart" "" "重启 systemd unit（框架键位 super+Escape 用）"
  args.process "$@"

  if args.has "--restart"; then
    sys_sxhkd_restart
    return
  fi

  local replace=0
  args.has "--replace" && replace=1
  if ! sys_sxhkd_run "$replace"; then
    [ -z "${SXHKD_ERROR:-}" ] || printf '%s\n' "$SXHKD_ERROR" >&2
    return 1
  fi
}
