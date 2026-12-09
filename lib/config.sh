#!/usr/bin/env bash
# config.sh - 配置读取：defaults/default.conf 提供默认值，~/.config/omakase/local.conf 覆盖
#
# 脚本不写死本地路径/数值，一律走 omakase_conf <key> [默认值]。
# 值里允许以 `~/` 或 `$HOME/` 开头，读取时展开。

[[ -n "${_CONFIG_LOADED:-}" ]] && return 0
_CONFIG_LOADED=1

: "${XDG_CONFIG_HOME:=$HOME/.config}"
OMAKASE_CONF_DEFAULTS="${OMAKASE_CONF_DEFAULTS:-${OMAKASE_HOME:-}/defaults/default.conf}"
OMAKASE_CONF_LOCAL="${OMAKASE_CONF_LOCAL:-$XDG_CONFIG_HOME/omakase/local.conf}"

declare -A _OMAKASE_CONF=()

# 插件默认值来源：仓库插件 + 用户插件（目录名不参与，按文件 glob）
: "${OMAKASE_PLUGIN_REPO_DIR:=${OMAKASE_HOME:-}/plugins}"
: "${OMAKASE_PLUGIN_USER_DIR:=$XDG_CONFIG_HOME/omakase/plugins}"

# 插件的 defaults.conf：先仓库后用户，后者覆盖前者。
# 用 while read 而不是 $(...)：路径含空格时不会断。
_plugin_defaults_files() {
  local d
  for d in "$OMAKASE_PLUGIN_REPO_DIR"/*/defaults.conf "$OMAKASE_PLUGIN_USER_DIR"/*/defaults.conf; do
    [ -f "$d" ] && printf '%s\n' "$d"
  done
}

# 默认值文件列表：系统 -> 仓库插件 -> 用户插件（_plugin_defaults_files）
# 不包含 local.conf；调用方自己追加。
_defaults_files() {
  local d
  printf '%s\n' "$OMAKASE_CONF_DEFAULTS"
  while IFS= read -r d; do printf '%s\n' "$d"; done < <(_plugin_defaults_files)
}

_config_load() {
  local file line key value
  local -a files=()
  mapfile -t files < <(_defaults_files)
  files+=("$OMAKASE_CONF_LOCAL")
  for file in "${files[@]}"; do
    [ -f "$file" ] || continue
    while IFS= read -r line; do
      case "$line" in '' | '#'*) continue ;; esac
      key="${line%%=*}"
      value="${line#*=}"
      key="${key//[[:space:]]/}"
      value="${value%"${value##*[![:space:]]}"}"
      [ -n "$key" ] || continue
      # 逗号分隔的值在加载时规整：每项去两端空白、丢空项、再拼回逗号。
      # 读的时候就能直接 IFS=, 切，不用每处再做一遍防御。
      case "$value" in
        *,*)
          _normalize_list "$value"
          value="$_NORM_RESULT"
          ;;
      esac
      _OMAKASE_CONF["$key"]="$value"
    done < "$file"
  done
}

# 结果写进 _NORM_RESULT（不靠 echo，避免加载时为每个键 fork 一次）
_normalize_list() { # <value>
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
  _NORM_RESULT="$out"
}
_config_load

_expand_home() {
  # shellcheck disable=SC2088  # 这里要的就是字面量 `~/`
  local path="$1" tilde_prefix='~/'
  case "$path" in
    "$tilde_prefix"*) printf '%s' "$HOME/${path:2}" ;;
    '$HOME/'*) printf '%s' "$HOME/${path:6}" ;;
    *) printf '%s' "$path" ;;
  esac
}

omakase_conf() { # <key> [默认值]
  local value="${_OMAKASE_CONF[$1]-}"
  [ -n "$value" ] || value="${2:-}"
  _expand_home "$value"
}

omakase_conf_list() { # <key>：逗号分隔 → 一行一项（值在加载时已规整）
  local value
  value="$(omakase_conf "$1")"
  [ -n "$value" ] || return 0
  printf '%s\n' "${value//,/$'\n'}"
}

# 声明的 key：系统默认配置 + 各插件的 defaults.conf（一行一个，去重）
omakase_conf_keys() {
  local f
  local -a files=()
  mapfile -t files < <(_defaults_files)
  declare -A seen=()
  for f in "${files[@]}"; do
    [ -f "$f" ] || continue
    while IFS= read -r key; do
      [ -n "$key" ] || continue
      [ -n "${seen[$key]:-}" ] && continue
      seen[$key]=1
      printf '%s\n' "$key"
    done < <(grep -vE '^[[:space:]]*(#|$)' "$f" | cut -d= -f1)
  done
}

# 被多个默认值文件重复声明的 key（后一个会静默覆盖前一个，值得报一声）
# 同一层内被重复声明的 key：仓库内部、或用户目录内部。
# 跨层（用户覆盖仓库）是设计上允许的，不算问题。
omakase_conf_duplicate_keys() {
  local layer d
  for layer in "$OMAKASE_PLUGIN_REPO_DIR" "$OMAKASE_PLUGIN_USER_DIR"; do
    [ -d "$layer" ] || continue
    for d in "$layer"/*/defaults.conf; do
      [ -f "$d" ] && grep -vE '^[[:space:]]*(#|$)' "$d" | cut -d= -f1 | sed 's/[[:space:]]//g'
    done | sort | uniq -d
  done | sort -u
}

# 某个 key 的默认值（不看 local.conf），用于 doctor 判断“这个键是不是数值型”。
# 与 _config_load 一致：后面的文件覆盖前面的，所以取最后一个命中值。
omakase_conf_default() {
  local key="$1" f line k found=""
  local -a files=()
  mapfile -t files < <(_defaults_files)
  for f in "${files[@]}"; do
    [ -f "$f" ] || continue
    while IFS= read -r line; do
      case "$line" in '' | '#'*) continue ;; esac
      k="${line%%=*}"
      k="${k//[[:space:]]/}"
      [ "$k" = "$key" ] || continue
      found="${line#*=}"
      found="${found%"${found##*[![:space:]]}"}" # 与 _config_load 一致：去行尾空白
    done < "$f"
  done
  printf '%s' "$found"
}
