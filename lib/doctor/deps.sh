#!/usr/bin/env bash
# doctor/deps.sh - 依赖：sys 组件 dep 行 + 插件/开关/渲染目标，统一探测与展示

import core/args doctor/report doctor/plugin plugin/toggle sys/protocol

_DEPS_PREPARED=0
declare -ga _DEPS_ROWS=() _DEPS_OWNERS=() _DEPS_PROTO_SOURCES=()
declare -gA _DEPS_OWNER_SPECS=()

deps_prepare() {
  [ "$_DEPS_PREPARED" = 1 ] && return 0
  local owner level spec label component src
  local -A seen_owner=()
  while IFS= read -r component; do
    [ -n "$component" ] || continue
    src="$OMAKASE_HOME/lib/sys/$component.sh"
    [ -f "$src" ] || src="$OMAKASE_HOME/lib/sys/$component.py"
    while IFS=$'\t' read -r kind owner level spec label; do
      [ "$kind" = dep ] || continue
      [ -n "$owner" ] || continue
      _DEPS_ROWS+=("$owner"$'\t'"$level"$'\t'"$spec"$'\t'"$label")
      _DEPS_PROTO_SOURCES+=("$owner"$'\t'"sys/$component"$'\t'"$src")
      if [ -z "${seen_owner[$owner]:-}" ]; then
        seen_owner["$owner"]=1
        _DEPS_OWNERS+=("$owner")
        _DEPS_OWNER_SPECS["$owner"]="$spec"
      fi
    done < <(sys_protocol_call "$component" doctor)
  done < <(sys_capability_components)
  _DEPS_PREPARED=1
}

_deps_sys_rows() {
  deps_prepare
  [ "${#_DEPS_ROWS[@]}" -gt 0 ] || return 0
  printf '%s\n' "${_DEPS_ROWS[@]}"
}

deps_owner_spec() { # <组件>：取该组件的第一个检查项
  deps_prepare
  local spec="${_DEPS_OWNER_SPECS[$1]:-}"
  [ -n "$spec" ] || return 1
  printf '%s\n' "$spec"
}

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

deps_owner_check() { # <owner>：按已收集的依赖行检查，写 REQUIRES_MISSING/OPTIONAL_MISSING
  deps_prepare
  local want="$1" owner level spec label display
  REQUIRES_MISSING=""
  REQUIRES_OPTIONAL_MISSING=""
  while IFS=$'\t' read -r owner level spec label; do
    [ "$owner" = "$want" ] || continue
    _deps_spec_present "$spec" && continue
    display="$(_deps_spec_display "$spec")"
    display="${display//|//}"
    if [ "$level" = bad ]; then
      REQUIRES_MISSING="${REQUIRES_MISSING:+$REQUIRES_MISSING }$display"
    else
      REQUIRES_OPTIONAL_MISSING="${REQUIRES_OPTIONAL_MISSING:+$REQUIRES_OPTIONAL_MISSING }$display"
    fi
  done < <(printf '%s\n' "${_DEPS_ROWS[@]}")
  [ -z "$REQUIRES_MISSING" ]
}

_deps_plugin_rows() {
  local id dir requires group
  while IFS=$'\t' read -r id dir _ _ _ requires; do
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
  _deps_sys_rows
  _deps_plugin_rows
  _deps_toggle_rows
  _deps_render_rows
}

_deps_source_map() {
  deps_prepare
  local owner component src entry id dir bin
  for entry in "${_DEPS_PROTO_SOURCES[@]}"; do
    IFS=$'\t' read -r owner component src <<< "$entry"
    printf '%s\t%s\t%s\n' "$owner" "$component" "$src"
  done
  while IFS=$'\t' read -r id dir _ _ bin _; do
    if [ "$bin" != "-" ] && [ -n "$bin" ] && [ -f "$dir/$bin" ]; then
      printf 'plugin/%s\tplugin/%s\t%s\n' "$id" "$id" "$dir/$bin"
    fi
    if [ -x "$dir/toggle" ]; then
      printf 'toggle/%s\tplugin/%s\t%s\n' "$id" "$id" "$dir/toggle"
    fi
  done < <(doctor_plugin_scan)
}

deps_audit_cli() {
  {
    _deps_all_rows | awk -F'\t' 'BEGIN{OFS="\t"} {print "R",$1,$2,$3,$4}'
    _deps_source_map | awk -F'\t' 'BEGIN{OFS="\t"} {print "M",$1,$2,$3}'
  } | python3 "$OMAKASE_HOME/lib/doctor/deps_audit.py" "$OMAKASE_HOME"
}

doctor_deps_audit() {
  local owner kind item any=0 audit_out audit_rc=0
  _report_section '依赖一致性'
  audit_out="$(mktemp)"
  deps_audit_cli > "$audit_out" 2> /dev/null || audit_rc=$?
  if [ "$audit_rc" != 0 ]; then
    any=1
    _bad "依赖审计运行失败（rc=$audit_rc）" "检查 python3 与 lib/doctor/deps_audit.py 是否完整"
  fi
  while IFS=$'\t' read -r owner kind item; do
    [ -n "$owner" ] || continue
    any=1
    case "$kind" in
      undeclared) _bad "组件 $owner 使用了未声明的依赖：$item" "补对应组件的依赖声明，或改掉代码里的使用" ;;
      unused) _note "组件 $owner 声明了但代码未使用：$item（确认是否多余）" ;;
    esac
  done < "$audit_out"
  rm -f "$audit_out"
  [ "$any" = 1 ] || _ok "依赖声明与代码一致"
}

_deps_sys_owners() { # sys 组件 owner 去重
  deps_prepare
  [ "${#_DEPS_OWNERS[@]}" -gt 0 ] || return 0
  printf '%s\n' "${_DEPS_OWNERS[@]}"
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
  deps_prepare

  local owner level spec label key line
  local -a rows=()
  local -A seen_toggle=()
  mapfile -t rows < <(_deps_all_rows)
  # 同一插件的 plugin.conf requires 与 toggle requires 重复声明时，以开关的为准只报一次
  for line in "${rows[@]}"; do
    IFS=$'\t' read -r owner level spec label <<< "$line"
    case "$owner" in
      toggle/*) seen_toggle["${owner#*/}"$'\t'"$spec"]=1 ;;
    esac
  done
  for line in "${rows[@]}"; do
    IFS=$'\t' read -r owner level spec label <<< "$line"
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
