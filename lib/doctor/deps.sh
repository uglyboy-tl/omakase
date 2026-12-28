#!/usr/bin/env bash
# doctor/deps.sh - 组件依赖查询：插件/开关/渲染目标

import core/args doctor/plugin plugin/toggle theme/engine

_deps_spec_present() { # <检查项>
  local spec="$1" candidate
  local -a candidates=()
  case "$spec" in
    cmd:*)
      spec="${spec#cmd:}"
      if [[ $spec != *'|'* ]]; then
        command -v "$spec" > /dev/null 2>&1
        return
      fi
      IFS='|' read -r -a candidates <<< "$spec"
      for candidate in "${candidates[@]}"; do
        command -v "$candidate" > /dev/null 2>&1 && return 0
      done
      return 1
      ;;
    py:*)
      spec="${spec#py:}"
      case "$spec" in '' | *[!A-Za-z0-9_.]*) return 1 ;; esac
      python3 -c "import $spec" > /dev/null 2>&1
      ;;
    lib:*)
      spec="${spec#lib:}"
      case "$spec" in '' | *[!A-Za-z0-9_.]*) return 1 ;; esac
      candidate="lib$spec"
      [[ $spec == *'.so.'* ]] || candidate="lib$spec.so.1"
      python3 -c 'import ctypes, sys; ctypes.CDLL(sys.argv[1])' "$candidate" > /dev/null 2>&1
      ;;
    *) command -v "$spec" > /dev/null 2>&1 ;;
  esac
}

_deps_spec_display() { # <检查项>
  case "$1" in
    cmd:*) printf '%s\n' "${1#cmd:}" ;;
    *) printf '%s\n' "$1" ;;
  esac
}

_deps_plugin_rows() {
  local id dir requires group
  while IFS=$'\t' read -r id dir _ _ _ requires _ _ _; do
    [ "$requires" = "-" ] && requires=""
    [ -n "$requires" ] || continue
    for group in $requires; do
      printf 'plugin/%s\tbad\tcmd:%s\t%s\n' "$id" "$group" "$id"
    done
  done < <(doctor_plugin_scan)
}

_deps_toggle_rows() {
  local id dir rc group
  while IFS=$'\t' read -r id dir _; do
    [ -x "$dir/toggle" ] || continue
    rc=0
    plugin_toggle_requires "$dir" || rc=$?
    [ "$rc" = 0 ] || continue
    for group in $_PLUGIN_TOGGLE_REQUIRES_OUT; do
      printf 'toggle/%s\tbad\tcmd:%s\t%s\n' "$id" "$group" "$id"
    done
  done < <(doctor_plugin_scan)
}

_deps_render_rows() {
  local line app flags seen_apps=" "
  if theme_render_targets > /dev/null 2>&1; then
    for line in "${_THEME_RENDER_TARGETS[@]}"; do
      IFS='|' read -r app _ _ _ flags <<< "$line"
      [[ ",$flags," == *",always,"* ]] && continue
      case " $seen_apps " in *" $app "*) continue ;; esac
      seen_apps="$seen_apps$app "
      printf 'render\tnote\tcmd:%s\t%s\n' "$app" "$app"
    done
  fi
}

_deps_all_rows() {
  _deps_plugin_rows
  _deps_toggle_rows
  _deps_render_rows
}

_DEPS_ONLY_MISSING=0
_deps_emit() { # <组件> <级别> <检查项>
  local owner="$1" level="$2" spec="$3" status=missing
  _deps_spec_present "$spec" && status=present
  if [ "$_DEPS_ONLY_MISSING" = 1 ] && [ "$status" = present ]; then return 0; fi
  printf '%s\t%s\t%s\n' "$owner" "$(_deps_spec_display "$spec")" "$status"
}

deps_cli() {
  args.init "列出组件声明的依赖：一行「<组件>\t<需求>\t<present|missing>」"
  args.add_options "missing" "m" "只列缺失的"
  args.add_options "EXAMPLE" "--missing | cut -f2" "取缺失的命令/模块名"
  args.process "$@"
  _DEPS_ONLY_MISSING=0
  args.has "-m" "--missing" && _DEPS_ONLY_MISSING=1

  local owner level spec key line
  local -a rows=()
  local -A seen_toggle=()
  mapfile -t rows < <(_deps_all_rows)
  # 同一插件的 plugin.conf requires 与 toggle requires 重复声明时，以开关的为准只报一次
  for line in "${rows[@]}"; do
    IFS=$'\t' read -r owner level spec _ <<< "$line"
    case "$owner" in
      toggle/*) seen_toggle["${owner#*/}"$'\t'"$spec"]=1 ;;
    esac
  done
  for line in "${rows[@]}"; do
    IFS=$'\t' read -r owner level spec _ <<< "$line"
    [ -n "$owner" ] || continue
    case "$owner" in
      plugin/*)
        key="${owner#*/}"$'\t'"$spec"
        [ -z "${seen_toggle[$key]:-}" ] || continue
        ;;
    esac
    _deps_emit "$owner" "$level" "$spec"
  done
  return 0
}
