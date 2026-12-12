#!/usr/bin/env bash
# config.sh - 配置读取：defaults/default.conf 提供默认值，~/.config/omakase/local.conf 覆盖

import core/args core/path

OMAKASE_CONF_DEFAULTS_FILE="${OMAKASE_CONF_DEFAULTS_FILE:-${OMAKASE_HOME:-}/defaults/default.conf}"
OMAKASE_CONF_LOCAL_FILE="${OMAKASE_CONF_LOCAL_FILE:-$(path.config_dir)/local.conf}"

# 合并结果（key -> value）与加载标记
declare -gA _CONFIG_KV=()
declare -g _CONFIG_LOADED=0

# 插件目录的唯一定义处（plugin.sh 直接用这两个值）
: "${OMAKASE_PLUGIN_REPO_DIR:=${OMAKASE_HOME:-}/plugins}"
: "${OMAKASE_PLUGIN_USER_DIR:=$(path.config_dir)/plugins}"

# 用循环而不是 $(...)：路径含空格时不会断
_plugin_defaults_files() {
  local d
  for d in "$OMAKASE_PLUGIN_REPO_DIR"/*/defaults.conf "$OMAKASE_PLUGIN_USER_DIR"/*/defaults.conf; do
    [ -f "$d" ] && printf '%s\n' "$d"
  done
}

# 系统 -> 仓库插件 -> 用户插件；不含 local.conf
_config_defaults_files() {
  local d
  printf '%s\n' "$OMAKASE_CONF_DEFAULTS_FILE"
  while IFS= read -r d; do printf '%s\n' "$d"; done < <(_plugin_defaults_files)
}

# 逗号列表规整；结果写进 _CONFIG_LIST_OUT（不 echo，避免每个键 fork 一次）
_CONFIG_LIST_OUT=""
_normalize_list() {
  local item out=""
  local -a parts=()
  local IFS=','
  read -ra parts <<< "$1"
  for item in "${parts[@]}"; do
    item="${item#"${item%%[![:space:]]*}"}"
    item="${item%"${item##*[![:space:]]}"}"
    [ -n "$item" ] || continue
    out="${out:+$out,}$item"
  done
  _CONFIG_LIST_OUT="$out"
}

# 展开 ~/ 与 $HOME/ 两种写法
_expand_home() {
  # shellcheck disable=SC2088  # 这里要的就是字面量 `~/`
  local path="$1" tilde_prefix='~/'
  case "$path" in
    "$tilde_prefix"*) printf '%s' "$HOME/${path:2}" ;;
    '$HOME/'*) printf '%s' "$HOME/${path:6}" ;;
    *) printf '%s' "$path" ;;
  esac
}

_config_load() {
  local file line key value
  local -a files=()
  mapfile -t files < <(_config_defaults_files)
  files+=("$OMAKASE_CONF_LOCAL_FILE")
  for file in "${files[@]}"; do
    [ -f "$file" ] || continue
    while IFS= read -r line; do
      case "$line" in '' | '#'*) continue ;; esac
      key="${line%%=*}"
      value="${line#*=}"
      key="${key//[[:space:]]/}"
      value="${value#"${value%%[![:space:]]*}"}"
      value="${value%"${value##*[![:space:]]}"}"
      [ -n "$key" ] || continue
      case "$value" in
        *,*)
          _normalize_list "$value"
          value="$_CONFIG_LIST_OUT"
          ;;
      esac
      _CONFIG_KV["$key"]="$value"
    done < "$file"
  done
}

_config_ensure() {
  [ "$_CONFIG_LOADED" = 1 ] && return 0
  _CONFIG_LOADED=1
  _config_load
}

omakase_conf() { # <key> [默认值]
  _config_ensure
  local value="${_CONFIG_KV[$1]-}"
  [ -n "$value" ] || value="${2:-}"
  _expand_home "$value"
}

omakase_conf_list() { # <key>：逗号分隔 → 一行一项（值在加载时已规整）
  local value
  value="$(omakase_conf "$1")"
  [ -n "$value" ] || return 0
  printf '%s\n' "${value//,/$'\n'}"
}

omakase_conf_keys() {
  local f
  local -a files=()
  mapfile -t files < <(_config_defaults_files)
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
omakase_conf_duplicate_keys() {
  local layer d
  for layer in "$OMAKASE_PLUGIN_REPO_DIR" "$OMAKASE_PLUGIN_USER_DIR"; do
    [ -d "$layer" ] || continue
    for d in "$layer"/*/defaults.conf; do
      [ -f "$d" ] && grep -vE '^[[:space:]]*(#|$)' "$d" | cut -d= -f1 | sed 's/[[:space:]]//g'
    done | sort | uniq -d
  done | sort -u
}

# 某个 key 的默认值（只看 defaults，不看 local.conf），后面的文件覆盖前面的。
omakase_conf_default() {
  local key="$1" f line k found=""
  local -a files=()
  mapfile -t files < <(_config_defaults_files)
  for f in "${files[@]}"; do
    [ -f "$f" ] || continue
    while IFS= read -r line; do
      case "$line" in '' | '#'*) continue ;; esac
      k="${line%%=*}"
      k="${k//[[:space:]]/}"
      [ "$k" = "$key" ] || continue
      found="${line#*=}"
      found="${found%"${found##*[![:space:]]}"}"
    done < "$f"
  done
  printf '%s' "$found"
}

config_cli() {
  args.init "读配置值：一行一个，与参数同序"
  args.add_options "ARG" "键" "配置键名，可给多个"
  args.add_options "EXAMPLE" "font_family volume_step" "一次读多个键"
  args.process "$@"
  # shellcheck disable=SC2155 # nameref 拆两句会变成给目标赋值
  declare -n pos=$(args.args)
  if [ "${#pos[@]}" -eq 0 ]; then
    args.show_help >&2
    return 1
  fi
  local key
  for key in "${pos[@]}"; do
    omakase_conf "$key"
    printf '\n'
  done
}
