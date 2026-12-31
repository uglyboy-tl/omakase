#!/usr/bin/env bash
# sys/backend_utils.sh - 后端组件共用的小工具：候选校验、枚举可用项、配置值解析

sys_backend_is_known() { # <value> <candidate...>
  local value="${1:-}" b
  shift
  [ "$value" = auto ] && return 0
  for b in "$@"; do
    [ "$b" = "$value" ] && return 0
  done
  return 1
}

sys_backend_choices_emit() { # <available_fn> <candidate...>
  local fn="$1" b
  shift
  for b in "$@"; do
    "$fn" "$b" && printf '%s\n' "$b"
  done
  return 0
}

sys_backend_resolve_checked() { # <config_key> <available_fn> <value> <candidate...>
  local key="$1" fn="$2" value="${3:-auto}" b
  shift 3
  if ! sys_backend_is_known "$value" "$@"; then
    printf '%s 只能是 auto %s：%s\n' "$key" "$*" "$value" >&2
    return 1
  fi
  _SYS_BACKEND_RESOLVED=""
  if [ "$value" != auto ] && "$fn" "$value"; then
    _SYS_BACKEND_RESOLVED="$value"
    return 0
  fi
  for b in "$@"; do
    "$fn" "$b" && {
      _SYS_BACKEND_RESOLVED="$b"
      return 0
    }
  done
  printf '%s 无可用后端：%s\n' "$key" "$*" >&2
  return 1
}
