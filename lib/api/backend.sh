#!/usr/bin/env bash
# api/backend.sh - 统一后端配置：列出域 / 可用候选 / 校验并写配置 / 恢复默认

import core/args
import config/engine
import sys/protocol

_backend_find_domain() { # <domain>：输出 component|domain|label|config_key
  local row component domain label key
  while IFS='|' read -r component domain label key; do
    [ "$domain" = "${1:-}" ] || continue
    printf '%s|%s|%s|%s\n' "$component" "$domain" "$label" "$key"
    return 0
  done < <(sys_backend_domains)
  return 1
}

_backend_resolve_current() { # <component> <config_key>：输出实际解析到的后端，失败输出无可用
  local component="$1" key="$2" value resolved
  omakase_conf_var value "$key" auto
  [ -n "$value" ] || value=auto
  if resolved="$(sys_protocol_call "$component" resolve "$value" 2> /dev/null)"; then
    printf '%s' "$resolved"
  else
    printf '无可用'
  fi
}

backend_cli() {
  args.name "omakase backend"
  args.init "后端配置：列出后端域 / 查看可用候选 / 设置 / 恢复默认"
  args.add_options "reset" "" "恢复某个后端域对应配置的默认值" "DOMAIN"
  args.add_options "ARG" "域 [值]" "后端域 id；给值则校验后写入配置"
  args.process "$@"
  local _args_name
  args.args _args_name
  declare -n pos="$_args_name"

  if args.has "--reset"; then
    local reset_domain=""
    args.get.into reset_domain "--reset"
    local row component domain label key
    row="$(_backend_find_domain "$reset_domain")" || {
      printf 'omakase backend: 未知后端域：%s\n' "$reset_domain" >&2
      return 1
    }
    IFS='|' read -r component domain label key <<< "$row"
    config_reset "$key"
    return
  fi

  if [ "${#pos[@]}" -eq 0 ]; then
    local row component domain label key current
    while IFS='|' read -r component domain label key; do
      current="$(_backend_resolve_current "$component" "$key")"
      printf '%s\t%s\t%s\n' "$domain" "$label" "$current"
    done < <(sys_backend_domains)
    return 0
  fi

  local row component domain label key
  row="$(_backend_find_domain "${pos[0]}")" || {
    printf 'omakase backend: 未知后端域：%s\n' "${pos[0]}" >&2
    return 1
  }
  IFS='|' read -r component domain label key <<< "$row"

  if [ "${#pos[@]}" -eq 1 ]; then
    sys_protocol_call "$component" resolve --choices
    return
  fi
  if [ "${#pos[@]}" -gt 2 ]; then
    printf 'omakase backend: 用法 omakase backend [--reset] <域> [值]\n' >&2
    return 1
  fi
  local value="${pos[1]}" out=""
  if [ -z "$value" ]; then
    printf 'omakase backend: %s 值不能为空（用 omakase backend %s 查看候选）\n' "$label" "$domain" >&2
    return 1
  fi
  if [ "$value" = auto ]; then
    printf 'omakase backend: auto 是默认解析规则；用 omakase backend --reset %s 恢复默认\n' "$domain" >&2
    return 1
  fi
  if ! out="$(sys_protocol_call "$component" resolve "$value" 2>&1)"; then
    printf 'omakase backend: %s\n' "${out:-$label 值无效或当前不可用：$value}" >&2
    return 1
  fi
  if [ "$out" != "$value" ]; then
    printf 'omakase backend: %s 当前不可用（会回退 %s）\n' "$value" "$out" >&2
    return 1
  fi
  config_set "$key" "$value" || return 1
  printf '已设置%s: %s\n' "$label" "$value"
}
