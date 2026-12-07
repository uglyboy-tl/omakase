#!/usr/bin/env bash
# config.sh - 配置读取：share/defaults/default.conf 提供默认值，~/.config/omakase/local.conf 覆盖
#
# 脚本不写死本地路径/数值，一律走 omakase_conf <key> [默认值]。
# 值里允许以 `~/` 或 `$HOME/` 开头，读取时展开。

[[ -n "${_CONFIG_LOADED:-}" ]] && return 0
_CONFIG_LOADED=1

: "${XDG_CONFIG_HOME:=$HOME/.config}"
OMAKASE_CONF_DEFAULTS="${OMAKASE_CONF_DEFAULTS:-${OMAKASE_HOME:-}/share/defaults/default.conf}"
OMAKASE_CONF_LOCAL="${OMAKASE_CONF_LOCAL:-$XDG_CONFIG_HOME/omakase/local.conf}"

declare -A _OMAKASE_CONF=()

_config_load() {
  local file line key value
  for file in "$OMAKASE_CONF_DEFAULTS" "$OMAKASE_CONF_LOCAL"; do
    [ -f "$file" ] || continue
    while IFS= read -r line; do
      case "$line" in '' | '#'*) continue ;; esac
      key="${line%%=*}"
      value="${line#*=}"
      key="${key//[[:space:]]/}"
      value="${value%"${value##*[![:space:]]}"}"
      [ -n "$key" ] || continue
      _OMAKASE_CONF["$key"]="$value"
    done < "$file"
  done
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

omakase_conf_list() { # <key>：逗号分隔 → 一行一项（两端空白去掉，允许 `a, b` 这种写法）
  local value item
  value="$(omakase_conf "$1")"
  [ -n "$value" ] || return 0
  # 用 read 逐项读，不用 `for item in $value`：后者会做路径展开（值里的 * 会变文件名）
  while IFS= read -r item; do
    item="${item#"${item%%[![:space:]]*}"}"
    item="${item%"${item##*[![:space:]]}"}"
    [ -n "$item" ] && printf '%s\n' "$item"
  done <<< "${value//,/$'\n'}"
}

omakase_conf_keys() { # 默认配置里声明的 key（一行一个）
  [ -f "$OMAKASE_CONF_DEFAULTS" ] || return 0
  grep -vE '^[[:space:]]*(#|$)' "$OMAKASE_CONF_DEFAULTS" | cut -d= -f1
}
