#!/usr/bin/env bash
# sxhkd.sh - sxhkd 配置发现（唯一来源）：主配置 + conf.d 片段
#
# 两个调用点共用同一套文件列表：启动（`sxhkd -c 主配置 片段...`）与快捷键一览。

[[ -n "${_SXHKD_LIB_LOADED:-}" ]] && return 0
_SXHKD_LIB_LOADED=1

: "${XDG_CONFIG_HOME:=$HOME/.config}"
# 目录可由 SXHKD_CONF_DIR 或 SXHKD_DIR 覆盖（测试用）
SXHKD_CONF_DIR="${SXHKD_CONF_DIR:-${SXHKD_DIR:-$XDG_CONFIG_HOME/sxhkd}}"

# 按加载顺序输出配置文件绝对路径，每行一个：
#   主配置 sxhkdrc -> conf.d/*.sxhkd（框架片段约定）-> *.conf（历史写法，保留兼容）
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

# sxhkd 启动参数：`-c <主配置> <其余...>`；没有任何配置时返回 1。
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
