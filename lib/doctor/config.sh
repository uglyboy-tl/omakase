#!/usr/bin/env bash
# doctor/config.sh - 配置自省：键枚举、同层重复键、只看 defaults 的默认值
# 只给 `omakase doctor` 用，所以不放在 config.sh（读取链路）里。

import config

_doctor_plugin_defaults_files() {
  local d
  for d in "$OMAKASE_PLUGIN_REPO_DIR"/*/defaults.conf "$OMAKASE_PLUGIN_USER_DIR"/*/defaults.conf; do
    [ -f "$d" ] && printf '%s\n' "$d"
  done
}

_doctor_config_defaults_files() {
  local d
  printf '%s\n' "$OMAKASE_CONF_DEFAULTS_FILE"
  while IFS= read -r d; do printf '%s\n' "$d"; done < <(_doctor_plugin_defaults_files)
}

doctor_conf_keys() {
  local f
  local -a files=()
  mapfile -t files < <(_doctor_config_defaults_files)
  declare -A seen=()
  for f in "${files[@]}"; do
    [ -f "$f" ] || continue
    while IFS= read -r key; do
      [ -n "$key" ] || continue
      [ -n "${seen[$key]:-}" ] && continue
      seen[$key]=1
      printf '%s\n' "$key"
    done < <(grep -vE '^[[:space:]]*(#|$)' "$f" | cut -d= -f1 | sed 's/[[:space:]]*$//')
  done
}

# 同一层内被重复声明的 key；跨层（用户覆盖仓库）是设计上允许的，不算问题。
doctor_conf_duplicate_keys() {
  local layer d
  for layer in "$OMAKASE_PLUGIN_REPO_DIR" "$OMAKASE_PLUGIN_USER_DIR"; do
    [ -d "$layer" ] || continue
    for d in "$layer"/*/defaults.conf; do
      [ -f "$d" ] && grep -vE '^[[:space:]]*(#|$)' "$d" | cut -d= -f1 | sed 's/[[:space:]]//g'
    done | sort | uniq -d
  done | sort -u
}

# 某个 key 的默认值（只看 defaults，不看 local.conf），后面的文件覆盖前面的。
doctor_conf_default() {
  local key="$1" f line k found=""
  local -a files=()
  mapfile -t files < <(_doctor_config_defaults_files)
  for f in "${files[@]}"; do
    [ -f "$f" ] || continue
    while IFS= read -r line; do
      case "$line" in '' | '#'*) continue ;; esac
      k="${line%%=*}"
      k="${k//[[:space:]]/}"
      [ "$k" = "$key" ] || continue
      found="${line#*=}"
      found="${found%"${found##*[![:space:]]}"}"
      case "$found" in
        \"*\")
          found="${found#\"}"
          found="${found%\"}"
          ;;
        \'*\')
          found="${found#\'}"
          found="${found%\'}"
          ;;
      esac
    done < "$f"
  done
  printf '%s' "$found"
}

# 锁屏预设来自 service.py 的 LOCKER_PRESETS：加预设不用改这里
doctor_conf_locker_presets() {
  [ -n "${OMAKASE_HOME:-}" ] || return 0
  sed -n '/^LOCKER_PRESETS = {/,/^}/p' "$OMAKASE_HOME/lib/sys-screensaver/service.py" 2> /dev/null |
    grep -oE '"[A-Za-z0-9_-]+":' | tr -d '":'
}
