#!/usr/bin/env bash
# doctor/deps.sh - 组件依赖：描述文件发现、通用探测、按域展示与 deps 子命令
#
# 依赖声明是纯数据：组件只放 requires 描述文件（格式见 lib/requires.conf），
# 插件 / 开关 / 渲染目标沿用各自既有接口，由本文件归一化成同一组行后统一探测。

import core/args doctor/report doctor/plugin requires plugin/toggle sys/protocol

_DEPS_PREPARED=0
declare -ga _DEPS_FILES=() _DEPS_ROWS=() _DEPS_FILE_OWNERS=() _DEPS_OWNERS=() _DEPS_PROTO_SOURCES=()
declare -gA _DEPS_OWNER_SPECS=()

deps_prepare() {
  [ "$_DEPS_PREPARED" = 1 ] && return 0
  local f owner level spec label component src
  local -A seen_owner=() seen_file_owner=()
  mapfile -t _DEPS_FILES < <(requires_descriptor_files)
  for f in "${_DEPS_FILES[@]}"; do
    while IFS=$'\t' read -r owner level spec label; do
      _DEPS_ROWS+=("$owner"$'\t'"$level"$'\t'"$spec"$'\t'"$label")
      if [ -z "${seen_file_owner[$f$'\t'$owner]:-}" ]; then
        seen_file_owner["$f"$'\t'"$owner"]=1
        _DEPS_FILE_OWNERS+=("$f"$'\t'"$owner")
      fi
      if [ -z "${seen_owner[$owner]:-}" ]; then
        seen_owner["$owner"]=1
        _DEPS_OWNERS+=("$owner"$'\t'"$f")
        _DEPS_OWNER_SPECS["$owner"]="$spec"
      fi
    done < <(requires_rows "$f")
  done
  # sys 组件的依赖由组件代码的 requires 协议给出，不再读 requires.conf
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
        _DEPS_OWNERS+=("$owner"$'\t'"-")
        _DEPS_OWNER_SPECS["$owner"]="$spec"
      fi
    done < <(sys_protocol_call "$component" doctor)
  done < <(sys_capability_components)
  _DEPS_PREPARED=1
}

_deps_descriptor_rows() {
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

deps_owner_check() { # <owner>：按已收集的依赖行检查，写 REQUIRES_MISSING/OPTIONAL_MISSING
  deps_prepare
  local want="$1" owner level spec label display
  REQUIRES_MISSING=""
  REQUIRES_OPTIONAL_MISSING=""
  while IFS=$'\t' read -r owner level spec label; do
    [ "$owner" = "$want" ] || continue
    requires_spec_present "$spec" && continue
    case "$spec" in
      cmd:*)
        display="${spec#cmd:}"
        display="${display//|//}"
        ;;
      *) display="$(requires_spec_display "$spec")" ;;
    esac
    if [ "$level" = bad ]; then
      REQUIRES_MISSING="${REQUIRES_MISSING:+$REQUIRES_MISSING }$display"
    else
      REQUIRES_OPTIONAL_MISSING="${REQUIRES_OPTIONAL_MISSING:+$REQUIRES_OPTIONAL_MISSING }$display"
    fi
  done < <(printf '%s\n' "${_DEPS_ROWS[@]}")
  [ -z "$REQUIRES_MISSING" ]
}
_deps_record() { # <级别> <检查项> <说明>
  local level="$1" spec="$2" label="$3" hit spec_show
  if hit="$(requires_spec_resolve "$spec")"; then
    _ok "$label：$hit"
  else
    spec_show="$(requires_spec_display "$spec")"
    if [ "$level" = bad ]; then
      _bad "$label 缺少：$spec_show" "$(requires_spec_fix "$spec")"
    else
      _note "$label 未装：$spec_show"
    fi
  fi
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
  _deps_descriptor_rows
  _deps_plugin_rows
  _deps_toggle_rows
  _deps_render_rows
}

_deps_source_map() {
  deps_prepare
  local f component src owner entry id dir bin
  for f in "${_DEPS_FILES[@]}"; do
    component="$(requires_descriptor_component "$f")"
    [ "$component" = core ] && continue
    while IFS= read -r src; do
      for entry in "${_DEPS_FILE_OWNERS[@]}"; do
        IFS=$'\t' read -r entry owner <<< "$entry"
        if [ "$entry" = "$f" ]; then
          printf '%s\t%s\t%s\n' "$owner" "$component" "$src"
        fi
      done
    done < <(requires_descriptor_sources "$f")
  done < <(printf '%s\n' "${_DEPS_FILES[@]}")

  local owner component src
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
  local owner kind item any=0 f
  _report_section '依赖一致性'
  deps_prepare
  for f in "${_DEPS_FILES[@]}"; do
    while IFS=$'\t' read -r owner kind; do
      [ -n "$owner" ] || continue
      any=1
      _bad "requires 描述格式错误 $owner：$kind" "按「组件/级别/检查项/说明」四列修正该行（级别 bad|note，检查项 cmd:/py:/lib:）"
    done < <(requires_validate_file "$f")
  done
  local audit_out audit_rc=0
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
      undeclared) _bad "组件 $owner 使用了未声明的依赖：$item" "在对应 requires 声明里补上 $item，或改掉代码里的使用" ;;
      unused) _note "组件 $owner 声明了但代码未使用：$item（确认是否多余）" ;;
    esac
  done < "$audit_out"
  rm -f "$audit_out"
  local src
  for src in "$OMAKASE_HOME"/lib/api/*.sh "$OMAKASE_HOME"/lib/api/*/*.sh \
    "$OMAKASE_HOME"/lib/sys/*.sh "$OMAKASE_HOME"/lib/sys/*.py \
    "$OMAKASE_HOME"/lib/ui-*.sh "$OMAKASE_HOME"/lib/sys-*.sh; do
    [ -f "$src" ] || continue
    grep -q 'requires_check_self' "$src" 2> /dev/null || continue
    if ! requires_descriptor_for_source "$src"; then
      any=1
      _bad "组件 ${src#"$OMAKASE_HOME"/} 调用了 requires_check_self 但没有对应描述文件" \
        "在组件旁补 requires.conf 或 <file>.requires.conf"
    fi
  done
  [ "$any" = 1 ] || _ok "依赖声明与代码一致"
}

_deps_descriptor_owners() { # <owner>\t<descriptor_file>（去重）
  deps_prepare
  [ "${#_DEPS_OWNERS[@]}" -gt 0 ] || return 0
  printf '%s\n' "${_DEPS_OWNERS[@]}"
}
doctor_deps() {
  local owner level spec label any=0
  _report_section '核心依赖'
  while IFS=$'\t' read -r owner level spec label; do
    [ "$owner" = core ] || continue
    any=1
    _deps_record "$level" "$spec" "$label"
  done < <(_deps_descriptor_rows)
  [ "$any" = 1 ] || _detail "  （lib/requires.conf 为空或缺失）"
}

_DEPS_ONLY_MISSING=0
_DEPS_RC=0
_deps_emit() { # <组件> <级别> <检查项>
  local owner="$1" level="$2" spec="$3" status=missing
  requires_spec_present "$spec" && status=present
  if [ "$_DEPS_ONLY_MISSING" = 1 ] && [ "$status" = present ]; then return 0; fi
  printf '%s\t%s\t%s\n' "$owner" "$(requires_spec_display "$spec")" "$status"
  if [ "$status" = missing ] && [ "$owner" = core ] && [ "$level" = bad ]; then _DEPS_RC=1; fi
}

deps_cli() {
  args.init "列出组件声明的依赖：一行「<组件>\t<需求>\t<present|missing>」"
  args.add_options "missing" "m" "只列缺失的"
  args.add_options "EXAMPLE" "--missing | cut -f2" "取缺失的命令/模块名"
  args.process "$@"
  _DEPS_ONLY_MISSING=0
  _DEPS_RC=0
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
  return "$_DEPS_RC"
}
