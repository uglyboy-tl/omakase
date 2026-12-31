#!/usr/bin/env bash
# sys/backend.sh - 后端配置能力：读取 capabilities.conf、动态调用组件协议、sys-backend CLI

import core/args config/engine

_SYS_CAPABILITIES_FILE="$OMAKASE_HOME/lib/sys/capabilities.conf"

# 列所有可配置后端：component|label|config_key
sys_backend_components() {
  local component label key
  while IFS='|' read -r component label key || [ -n "$component" ]; do
    case "$component" in '' | '#'*) continue ;; esac
    printf '%s|%s|%s\n' "$component" "$label" "$key"
  done < "$_SYS_CAPABILITIES_FILE"
}

sys_backend_call() { # <component> <action> [args...]
  local component="$1" action="$2"
  shift 2
  import "sys/$component" || return 1
  case "$action" in
    resolve)
      if [ "${1:-}" = --choices ]; then
        "sys_${component}_backend_choices"
      else
        "sys_${component}_backend_resolve" "${1:-auto}" || return 1
        printf '%s\n' "$REPLY"
      fi
      ;;
    available)
      "sys_${component}_backend_available"
      ;;
    doctor)
      "sys_${component}_backend_doctor"
      ;;
    *)
      printf 'sys/backend: 未知动作：%s\n' "$action" >&2
      return 1
      ;;
  esac
}

_sys_backend_find_component() { # <component>：输出 component|label|config_key
  local component label key
  while IFS='|' read -r component label key || [ -n "$component" ]; do
    [ "$component" = "${1:-}" ] || continue
    printf '%s|%s|%s\n' "$component" "$label" "$key"
    return 0
  done < <(sys_backend_components)
  return 1
}

_sys_backend_write_current() { # <component> <config_key> <输出文件>
  local component="$1" key="$2" out="$3" configured="" resolved=""
  omakase_conf_var configured "$key" auto
  if ! resolved="$(sys_backend_call "$component" resolve "$configured" 2> /dev/null)"; then
    return 1
  fi
  if [ "$configured" = auto ]; then
    printf 'auto（当前：%s）' "$resolved" > "$out"
  else
    printf '%s' "$resolved" > "$out"
  fi
}

_sys_backend_list() {
  local i component label key row
  local -a components=() labels=() keys=() pids=()
  while IFS='|' read -r component label key || [ -n "$component" ]; do
    components+=("$component")
    labels+=("$label")
    keys+=("$key")
  done < <(sys_backend_components)

  local tmpdir old_trap
  tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/omakase-backend.XXXXXX")"
  old_trap="$(trap -p EXIT)"
  trap 'rm -rf "$tmpdir"' EXIT
  for i in "${!components[@]}"; do
    _sys_backend_write_current "${components[i]}" "${keys[i]}" "$tmpdir/$i" &
    pids+=("$!")
  done
  for i in "${!components[@]}"; do
    wait "${pids[i]}" 2> /dev/null || true
    row=""
    IFS= read -r row < "$tmpdir/$i" || true
    [ -n "$row" ] || continue
    printf '%s\t%s\t%s\n' "${components[i]}" "${labels[i]}" "$row"
  done
  rm -rf "$tmpdir"
  if [ -n "$old_trap" ]; then
    eval "$old_trap"
  else
    trap - EXIT
  fi
}

sys_backend_cli() {
  args.name "omakase sys-backend"
  args.init "后端配置：--list [后端] 列出可用后端或候选 / --set <后端> <值|auto> 设置"
  args.add_options "list" "l" "列出可用后端及当前值；给后端名时列出该后端可用候选（含 auto）"
  args.add_options "available" "" "检查是否存在可用后端域"
  args.add_options "set" "" "设置某个后端的值；auto 或 auto（当前：...）表示恢复默认" "COMPONENT"
  args.add_options "ARG" "后端或值" "--list 的后端名，或 --set 的值"
  args.add_options "EXAMPLE" "--list" "列出可用后端及当前值"
  args.add_options "EXAMPLE" "--list screenshot" "列出截图后端可用选项（含 auto）"
  args.add_options "EXAMPLE" "--set screenshot auto" "恢复截图后端默认值"
  args.add_options "EXAMPLE" "--set screenshot maim" "切换截图后端"
  args.process "$@"

  local _args_name
  args.args _args_name
  declare -n pos="$_args_name"

  local row component label key
  if args.has "--available"; then
    [ -n "$(_sys_backend_list)" ]
    return
  fi
  if args.has "-l" "--list"; then
    if [ "${#pos[@]}" -eq 0 ]; then
      _sys_backend_list
      return 0
    fi
    row="$(_sys_backend_find_component "${pos[0]}")" || {
      printf 'omakase sys-backend: 未知后端：%s\n' "${pos[0]}" >&2
      return 1
    }
    IFS='|' read -r component label key <<< "$row"
    local auto_value
    auto_value="$(sys_backend_call "$component" resolve auto 2> /dev/null || printf '无可用')"
    printf 'auto（当前：%s）\n' "$auto_value"
    sys_backend_call "$component" resolve --choices
    return 0
  fi

  if args.has "--set"; then
    local set_component=""
    args.get.into set_component "--set"
    row="$(_sys_backend_find_component "$set_component")" || {
      printf 'omakase sys-backend: 未知后端：%s\n' "$set_component" >&2
      return 1
    }
    IFS='|' read -r component label key <<< "$row"
    local value="${pos[0]:-}" out=""
    if [ "$value" = auto ] || [[ $value == auto（* ]]; then
      config_reset "$key"
      printf '已恢复默认%s\n' "$label"
      return 0
    fi
    if ! out="$(sys_backend_call "$component" resolve "$value" 2>&1)"; then
      printf 'omakase sys-backend: %s\n' "$out" >&2
      return 1
    fi
    if [ "$out" != "$value" ]; then
      printf 'omakase sys-backend: %s 当前不可用（会回退 %s）\n' "$value" "$out" >&2
      return 1
    fi
    config_set "$key" "$value" || return 1
    printf '已设置%s: %s\n' "$label" "$value"
    return 0
  fi

  args.show_help >&2
  return 1
}
