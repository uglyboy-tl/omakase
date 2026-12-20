#!/usr/bin/env bash
# sys/protocol.sh - 调用 sys 组件的统一后端/依赖协议
# 组件协议：<component> resolve [--choices] [value] | doctor
# resolve 是轻量运行时逻辑；doctor 是重量检查输出（check 行与依赖 dep 行）
# Bash 组件实现 sys_<component>_backend；Python screensaver 用 --sys-backend 子入口。

_SYS_CAPABILITIES_FILE="$OMAKASE_HOME/lib/sys/capabilities.conf"
if [ ! -r "$_SYS_CAPABILITIES_FILE" ]; then
  printf 'sys/protocol: 缺少或不可读能力清单：%s\n' "$_SYS_CAPABILITIES_FILE" >&2
  return 1
fi

sys_capability_components() {
  local component domain label key
  while IFS='|' read -r component domain label key; do
    case "$component" in '' | '#'*) continue ;; esac
    printf '%s\n' "$component"
  done < "$_SYS_CAPABILITIES_FILE"
}

# 只列有可配置后端域的能力：component|domain|label|config_key
sys_backend_domains() {
  local component domain label key
  while IFS='|' read -r component domain label key; do
    case "$component" in '' | '#'*) continue ;; esac
    [ "$domain" = - ] && continue
    printf '%s|%s|%s|%s\n' "$component" "$domain" "$label" "$key"
  done < "$_SYS_CAPABILITIES_FILE"
}

sys_protocol_call() { # <component> <action> [args...]
  local component="$1" action="$2"
  shift 2
  case "$component" in
    screensaver)
      python3 "$OMAKASE_HOME/lib/sys/screensaver.py" --sys-backend "$action" "$@"
      ;;
    *)
      import "sys/$component" || return 1
      "sys_${component}_backend" "$action" "$@"
      ;;
  esac
}

# 后端组件共用的小工具：候选校验、枚举可用项、按优先级解析（结果写 _SYS_BACKEND_RESOLVED）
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

sys_backend_resolve_select() { # <available_fn> <configured> <candidate...>；指定值不可用时回退 auto
  local fn="$1" value="${2:-auto}" b
  shift 2
  _SYS_BACKEND_RESOLVED=""
  [ "$value" = auto ] || {
    "$fn" "$value" && {
      _SYS_BACKEND_RESOLVED="$value"
      return 0
    }
  }
  for b in "$@"; do
    "$fn" "$b" && {
      _SYS_BACKEND_RESOLVED="$b"
      return 0
    }
  done
  return 1
}

sys_backend_resolve_checked() { # <config_key> <available_fn> <value> <candidate...>
  local key="$1" fn="$2" value="${3:-auto}"
  shift 3
  if ! sys_backend_is_known "$value" "$@"; then
    printf '%s 只能是 auto %s：%s\n' "$key" "$*" "$value" >&2
    return 1
  fi
  sys_backend_resolve_select "$fn" "$value" "$@" || {
    printf '%s 无可用后端：%s\n' "$key" "$*" >&2
    return 1
  }
}

# doctor 动作的配置检查：输出 check 行（详细诊断只在这里做，运行时 resolve 不做）
sys_backend_doctor_check() { # <config_key> <available_fn> <candidate...>
  local key="$1" fn="$2" configured resolved domain list
  shift 2
  list="$*"
  domain="${key%_backend}"
  omakase_conf_var configured "$key" auto
  if ! sys_backend_is_known "$configured" "$@"; then
    printf 'check\tbad\t%s 只能是 auto %s：%s\t改成可用值（omakase backend %s 查看）\n' \
      "$key" "$list" "$configured" "$domain"
    return 0
  fi
  if ! sys_backend_resolve_select "$fn" "$configured" "$@"; then
    printf 'check\tbad\t%s 无可用后端：%s\t安装缺失命令或调整 %s（omakase backend %s 查看）\n' \
      "$key" "$list" "$key" "$domain"
    return 0
  fi
  resolved="$_SYS_BACKEND_RESOLVED"
  if [ "$configured" != auto ] && [ "$configured" != none ] && [ "$resolved" != "$configured" ]; then
    printf 'check\tnote\t%s=%s 当前不可用，运行时回退 %s\t安装缺失命令或恢复默认 auto（omakase backend %s 查看）\n' \
      "$key" "$configured" "$resolved" "$domain"
  fi
}
