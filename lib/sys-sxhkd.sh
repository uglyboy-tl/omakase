#!/usr/bin/env bash
# sxhkd.sh - sxhkd 配置发现（唯一来源）：启动与「快捷键一览」共用同一套文件列表

import core/args log

: "${XDG_CONFIG_HOME:=$HOME/.config}"
SXHKD_CONF_DIR="${SXHKD_CONF_DIR:-${SXHKD_DIR:-$XDG_CONFIG_HOME/sxhkd}}"
# 按加载顺序输出绝对路径，每行一个：主配置 sxhkdrc -> conf.d/*.sxhkd
# （框架片段约定）-> *.conf（历史写法，保留兼容）
sxhkd_conf_files() {
  local f
  if [ -f "$SXHKD_CONF_DIR/sxhkdrc" ]; then
    printf '%s\n' "$SXHKD_CONF_DIR/sxhkdrc"
  fi
  for f in "$SXHKD_CONF_DIR"/conf.d/*.sxhkd; do
    if [ -f "$f" ]; then printf '%s\n' "$f"; fi
  done
  for f in "$SXHKD_CONF_DIR"/*.conf; do
    if [ -f "$f" ]; then printf '%s\n' "$f"; fi
  done
  return 0
}

sxhkd_args() {
  local -a files=()
  mapfile -t files < <(sxhkd_conf_files)
  if [ "${#files[@]}" -eq 0 ]; then
    return 1
  fi
  printf '%s\n' -c "${files[0]}"
  if [ "${#files[@]}" -gt 1 ]; then
    printf '%s\n' "${files[@]:1}"
  fi
  return 0
}
# 外部启动的 sxhkd（bspwmrc、别人的重载键、会话 autostart）只加载 sxhkdrc，不带 conf.d 片段，
# 一旦先起来框架键位就失效且无法自愈。所以这里统一接管：拿到锁 → 杀掉已有实例 → 带片段重新
# exec；exec 前释放锁，避免自己活着时挡住下一次启动；unit 的 Restart=always 保证被外部杀掉后能夺回。
sxhkd_daemon() {
  args.init "快捷键守护进程（前台运行，由 systemd unit 拉起）"
  args.process "$@"

  command -v sxhkd > /dev/null 2>&1 || {
    printf 'sxhkd 未安装，请用你的包管理器装上\n' >&2
    return 1
  }

  local lock
  lock="${XDG_RUNTIME_DIR:-/tmp}/omakase-sxhkd-$(id -u).lock"
  # unit 拉起时 journal 收不到输出，见 lib/log.sh
  _sxhkd_log() {
    log.write sxhkd "$*"
    printf '%s\n' "$*" >&2
  }

  exec 9> "$lock"
  if ! flock -w 5 9; then
    _sxhkd_log "等待启动锁超时（$lock）"
    return 1
  fi

  # systemd 拉起时（INVOCATION_ID 存在）不与其他实例互杀：unit 是唯一持有者，
  # 此时再 pkill 会杀死 systemd 刚启动的自己，引发 restart 循环
  if [ -z "${INVOCATION_ID:-}" ] && pgrep -x sxhkd > /dev/null; then
    _sxhkd_log "接管已有实例 -> $(pgrep -ax sxhkd | tr '\n' ' ')"
    pkill -x sxhkd 2> /dev/null || true
    for _ in $(seq 1 20); do
      pgrep -x sxhkd > /dev/null || break
      sleep 0.1
    done
    pgrep -x sxhkd > /dev/null && pkill -9 -x sxhkd 2> /dev/null || true
  fi

  local -a sxhkd_argv=()
  mapfile -t sxhkd_argv < <(sxhkd_args)
  if [ "${#sxhkd_argv[@]}" -eq 0 ]; then
    printf '没找到 ~/.config/sxhkd/ 下的配置（sxhkdrc 或 conf.d/*.sxhkd）\n' >&2
    return 1
  fi

  flock -u 9
  exec 9>&-
  # systemd 模式下不清理其他实例，但要说一声：两份 sxhkd 会抢同一批键
  if [ -n "${INVOCATION_ID:-}" ] && [ "$(pgrep -c -x sxhkd)" -gt 1 ]; then
    _sxhkd_log "systemd 模式：另有 sxhkd 实例在跑（$(pgrep -ax sxhkd | tr '\n' ' ')），请手动清理"
  fi
  exec sxhkd "${sxhkd_argv[@]}"
}
