#!/usr/bin/env bash
# doctor/plugin.sh - doctor 专用的插件检查：坏目录 / alias 冲突 / 装配接线 / 开关 / 状态残留
#
# 这些只有 doctor 用，所以不放在 lib/plugin/ 里；公共能力从 common 与 alias 取。

import plugin/common plugin/alias doctor/report doctor/config

# 遍历插件，一次读 plugin.conf；每行 id<TAB>dir<TAB>fp<TAB>name<TAB>bin<TAB>requires
doctor_plugin_scan() {
  local id dir fp name bin requires
  while IFS=$'\t' read -r id dir fp _; do
    mapfile -t _PLUGIN_LINES 2> /dev/null < "$dir/plugin.conf" || continue
    plugin_field name
    name="$_PLUGIN_FIELD"
    plugin_field bin
    bin="$_PLUGIN_FIELD"
    plugin_field requires
    requires="$_PLUGIN_FIELD"
    # 空列用 - 占位：消费端都是 `IFS=$'\t' read`，连续 TAB 会被当空白折叠导致列错位
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$id" "$dir" "$fp" "${name:--}" "${bin:--}" "${requires:--}"
  done < <(plugin_scan_dirs)
}

# 已启用的第三方 id（render 产物的范围）
doctor_plugin_merged_ids() {
  local id dir
  while IFS=$'\t' read -r id dir; do
    printf '%s\n' "$id"
  done < <(plugin_merged_dirs)
}

# 启用列表里的 id（一行一个）：先触发 common 的缓存，再原样输出
doctor_plugin_enabled_ids() {
  plugin_enabled "" || true
  [ "${#_PLUGIN_ENABLED_CACHE[@]}" -gt 0 ] && printf '%s\n' "${_PLUGIN_ENABLED_CACHE[@]}"
  return 0
}

# 坏目录：dir<TAB>原因<TAB>修复建议（用户目录 id 缺失/非法；仓库相对 list.conf 的偏差）
doctor_plugin_bad_dirs() {
  local root="$_PLUGIN_REPO_DIR" dir name line
  local -A listed=()
  for dir in "$_PLUGIN_USER_DIR"/*/; do
    [ -d "$dir" ] || continue
    plugin_read_dir "$dir" || {
      printf '%s\t%s\t%s\n' "${dir%/}" "$_PLUGIN_BAD" '给该插件目录写合法 id 的 plugin.conf，或删掉这个目录'
      continue
    }
  done
  [ -d "$root" ] || return 0
  if [ ! -r "$root/list.conf" ]; then
    printf '%s\t%s\t%s\n' "$root/list.conf" '内置插件清单不存在或不可读' '恢复 plugins/list.conf 或重新检出仓库'
    return 0
  fi
  while IFS= read -r line; do
    listed[$line]=1
  done < "$root/list.conf"
  for dir in "$root"/*/; do
    [ -d "$dir" ] || continue
    name="${dir%/}"
    name="${name##*/}"
    if [ -z "${listed[$name]:-}" ]; then
      printf '%s\t%s\t%s\n' "${dir%/}" '未列入 plugins/list.conf' '把该目录加入 plugins/list.conf 或删掉该目录'
      continue
    fi
    [ -f "${dir}plugin.conf" ] || continue
    if ! plugin_read_dir "$dir"; then
      printf '%s\t%s\t%s\n' "${dir%/}" "$_PLUGIN_BAD" '给该插件目录写合法 id 的 plugin.conf，或删掉这个目录'
      continue
    fi
    if [ "$_PLUGIN_ID" != "$name" ]; then
      printf '%s\t%s\t%s\n' "${dir%/}" "目录名必须等于 id：$_PLUGIN_ID" '让目录名与 plugin.conf 的 id 一致'
    fi
  done
  for name in "${!listed[@]}"; do
    [ -f "$root/$name/plugin.conf" ] || printf '%s\t%s\t%s\n' "$root/$name" 'list.conf 列出了但缺少 plugin.conf' '补全该插件目录，或从 plugins/list.conf 移除这个 id'
  done
}

# 插件清单：一行一个「id<TAB>名称<TAB>别名列表」。全部在本进程内拼好：
# 每个字段一次 $( ) 的话，每次 fork 几百微秒，插件多了就明显。
doctor_plugin_registry_rows() {
  local id dir line name alias
  while IFS=$'\t' read -r id dir _; do
    name=""
    alias=""
    while IFS= read -r line; do
      case "$line" in
        name=*) name="${line#name=}" ;;
        alias=*) alias="${line#alias=}" ;;
      esac
    done < "$dir/plugin.conf"
    printf '%s\t%s\t%s\n' "$id" "$name" "$alias"
  done < <(plugin_scan_dirs)
}

# alias 冲突：kind<TAB>alias<TAB>who
doctor_plugin_alias_conflicts() {
  local -A owner=()
  local id aliases alias row
  local -a rows=()
  mapfile -t rows < <(doctor_plugin_registry_rows)
  for row in "${rows[@]}"; do
    IFS=$'\t' read -r id _ aliases <<< "$row"
    [ -n "$aliases" ] || continue
    for alias in $aliases; do
      if plugin_alias_reserved "$alias"; then
        printf 'reserved\t%s\t%s\n' "$alias" "$id"
        continue
      fi
      if [ -n "${owner[$alias]:-}" ]; then
        printf 'duplicate\t%s\t%s,%s\n' "$alias" "${owner[$alias]}" "$id"
        continue
      fi
      owner["$alias"]="$id"
    done
  done
}

# 装配接线：生成物里有没有这个插件的段落
doctor_plugin_wired() { # <id>
  plugin_find "$1" || return 1
  local dir="$_PLUGIN_DIR"
  if [ -f "$dir/polybar.ini" ]; then
    grep -qx "; omakase plugin: $1" "$_PLUGIN_OUT_POLYBAR" 2> /dev/null || return 1
  fi
  if [ -s "$dir/bindings.sxhkd" ]; then
    grep -qx "# omakase plugin: $1" "$_PLUGIN_OUT_SXHKD" 2> /dev/null || return 1
  fi
  return 0
}

# <id>：0 / 1
doctor_plugin_toggle_state() {
  local f="$_PLUGIN_STATE_DIR/$1.toggle" st
  if [ -f "$f" ] && read -r st < "$f" && [ "$st" = 1 ]; then printf '1'; else printf '0'; fi
}

doctor_mark() { if [ "$1" = 1 ]; then printf '开'; else printf '关'; fi; }

# 清单里是手写的路径（$HOME/...）：仓库不在默认位置时会指向不存在的文件，
# 而 polybar 遇到缺失的 include-file 会直接退出，所以替使用者看一眼。
doctor_plugin_includes() { # <清单文件>
  local list="$1" inc inc_exp
  local -a broken=()
  [ -f "$list" ] || return 0
  while IFS= read -r inc; do
    inc="${inc#*=}"
    inc="${inc#"${inc%%[![:space:]]*}"}"
    inc="${inc%"${inc##*[![:space:]]}"}"
    case "$inc" in
      '') continue ;;
      *'/plugins/'*)
        # 只做前缀展开，不用 eval：这行来自配置文本，不做命令求值也不分词
        case "$inc" in
          '$HOME/'*) inc_exp="$HOME/${inc:6}" ;;
          ~/*) inc_exp="$HOME/${inc:2}" ;;
          *) inc_exp="$inc" ;;
        esac
        # 第一方条目形如 …/plugins/<id>/polybar.ini；第三方生成物是 …/polybar/plugins.ini（不属于这里）
        case "$inc_exp" in
          */plugins/*/*.ini) [ -f "$inc_exp" ] || broken+=("$inc") ;;
        esac
        ;;
    esac
  done < <(grep -E '^[[:space:]]*include-file' "$list")
  if [ "${#broken[@]}" -gt 0 ]; then
    _bad "${list##*/} 里有 ${#broken[@]} 条 include 指向不存在的文件（仓库不在默认位置？）" "修正 plugins/polybar.ini 里的路径（或把仓库放到默认位置并跑 omakase-setup）"
    local b
    for b in "${broken[@]}"; do _detail "      $b"; done
  fi
}

# 插件读的配置键必须在它自己（或系统）的 defaults 里声明过：
# 运行时 `omakase config` 没有第二份默认值，拼错或漏声明只会静默拿到空。
doctor_plugin_conf_keys() {
  local id dir fp name bin requires file key declared any=0 found
  local -a bad=()
  declared=" $(doctor_conf_keys | tr '\n' ' ') "
  while IFS=$'\t' read -r id dir fp name bin requires; do
    [ "$bin" = "-" ] && continue
    [ -n "$bin" ] || continue
    file="$dir/$bin"
    [ -f "$file" ] || continue
    found="$(grep -oE 'omakase config[[:space:]]+[^;)#|]*|omakase[ _]conf(_list|_var)?[[:space:]]+[^;)#|]*' "$file" 2> /dev/null |
      sed -E 's/^omakase config[[:space:]]+//; s/^omakase[ _]conf_list[[:space:]]+//; s/^omakase[ _]conf_var[[:space:]]+[^[:space:]]+[[:space:]]+//; s/^omakase[ _]conf[[:space:]]+//' |
      tr ' ' '\n' | grep -E '^[a-z][a-z0-9_]*$' | sort -u || true)"
    [ -n "$found" ] || continue
    any=1
    while IFS= read -r key; do
      case "$declared" in *" $key "*) continue ;; esac
      bad+=("$id:$key")
    done <<< "$found"
  done < <(doctor_plugin_scan)
  if [ "${#bad[@]}" -gt 0 ]; then
    _bad "读了未声明的配置键：${bad[*]}" "把键写进插件自己的 defaults.conf（仓库插件由作者补，第三方写到用户插件目录）"
  elif [ "$any" = 1 ]; then
    _ok "插件读取的配置键都已声明"
  fi
}

_plugins_list() {
  local id dir fp name bin requires state any=0
  while IFS=$'\t' read -r id dir fp name bin requires; do
    any=1
    [ "$requires" = "-" ] && requires=""
    plugin_state "$id" "$fp" "$requires"
    state="$_PLUGIN_STATE"
    case "$state" in
      enabled | bundled) _ok "$(printf '%-12s %s' "$id" "$name")" ;;
      disabled) _note "$(printf '%-12s %s（未启用）' "$id" "$name")" ;;
      blocked) _bad "$(printf '%-12s %s（缺 %s）' "$id" "$name" "$_PLUGIN_MISSING")" "安装缺失依赖：$_PLUGIN_MISSING（omakase plugin info $id 看详情）" ;;
    esac
  done < <(doctor_plugin_scan)
  [ "$any" = 1 ] || _detail "  （没有发现插件）"
}

# 目录 id 缺失/非法与 alias 冲突：插件会静默消失或静默失效，必须报出来
_plugins_bad() {
  local kind alias who dir reason fix
  while IFS=$'\t' read -r dir reason fix; do
    [ -n "$dir" ] && _bad "$dir（$reason）" "$fix"
  done < <(doctor_plugin_bad_dirs)
  while IFS=$'\t' read -r kind alias who; do
    [ -n "$kind" ] || continue
    case "$kind" in
      reserved) _bad "插件 $who 的 alias「$alias」是保留字（${PLUGIN_ALIAS_RESERVED[*]}），不会生效" "改插件 plugin.conf 的 alias，避开保留字" ;;
      duplicate) _bad "两个插件抢同一个 alias「$alias」：$who（只有第一个生效）" "只留一个插件用该 alias（omakase plugin disable 另一个）" ;;
    esac
  done < <(doctor_plugin_alias_conflicts)
}

_plugins_outputs() {
  local f id wired=0 cfgdir="${XDG_CONFIG_HOME:-$HOME/.config}/polybar" cfg
  local -a stale=() all=()
  mapfile -t all < <(doctor_plugin_scan | cut -f1)
  for f in "$_PLUGIN_OUT_POLYBAR" "$_PLUGIN_OUT_SXHKD"; do
    [ -f "$f" ] || _bad "$(_shrink_path "$f") 不存在" "omakase plugin render（首次安装用 omakase-setup）"
  done
  while IFS= read -r id; do
    doctor_plugin_wired "$id" || stale+=("$id")
  done < <(doctor_plugin_merged_ids)
  if [ "${#stale[@]}" -gt 0 ]; then
    _bad "生成物少了这些插件的段落：${stale[*]}" "omakase plugin render"
  elif [ "${#all[@]}" -gt 0 ]; then
    _ok "生成物与启用列表一致"
  fi
  for cfg in "$cfgdir"/*.ini; do
    [ -f "$cfg" ] || continue
    grep -q "plugins/polybar.ini" "$cfg" 2> /dev/null && wired=1 && break
  done
  [ "$wired" = 1 ] || _note "没有任何 polybar 配置引用 plugins/polybar.ini：插件里的 bar 模块不会显示"
}

doctor_plugins() {
  _report_section 插件
  _plugins_list
  _plugins_bad
  _plugins_outputs
  doctor_plugin_includes "$OMAKASE_HOME/plugins/polybar.ini"
  doctor_plugin_conf_keys
}

doctor_state() {
  _report_section 状态残留
  local -A known=()
  local id f any=0
  while IFS=$'\t' read -r id _; do known["$id"]=1; done < <(plugin_scan_dirs)

  while IFS= read -r id; do
    [ -n "$id" ] || continue
    if [ -z "${known[$id]:-}" ]; then
      _bad "启用列表里的 $id 找不到插件目录" "omakase plugin disable $id"
      any=1
    elif plugin_bundled "$id"; then
      _note "第一方 $id 写进了启用列表（冗余，不影响功能）"
      any=1
    fi
  done < <(doctor_plugin_enabled_ids)

  for f in "$_PLUGIN_STATE_DIR"/*.toggle; do
    [ -f "$f" ] || continue
    id="${f##*/}"
    id="${id%.toggle}"
    [ -n "${known[$id]:-}" ] || {
      _note "开关状态 $id.toggle 对应的插件已删除（可删除该文件）"
      any=1
    }
  done

  [ "$any" = 1 ] || _ok "启用列表与开关状态都指向现存插件"
}

# <插件组> <开关组>：开关组的每个候选都在插件组里（开关更严格，满足它必满足插件组）
_requires_group_subset() {
  local alt IFS='|'
  local -A p=()
  local -a alts=()
  read -r -a alts <<< "$1"
  for alt in "${alts[@]}"; do p[$alt]=1; done
  read -r -a alts <<< "$2"
  for alt in "${alts[@]}"; do
    [ -n "${p[$alt]:-}" ] || return 1
  done
  return 0
}

# <plugin.conf requires> <toggle requires>：插件级每组都被开关的某组覆盖
_requires_covers() {
  local pg tg ok
  local -a pgs=() tgs=()
  read -r -a pgs <<< "$1"
  read -r -a tgs <<< "$2"
  for pg in "${pgs[@]}"; do
    ok=0
    for tg in "${tgs[@]}"; do
      if _requires_group_subset "$pg" "$tg"; then
        ok=1
        break
      fi
    done
    [ "$ok" = 1 ] || return 1
  done
  return 0
}

doctor_toggles() {
  local id dir fp name bin requires any=0 rc
  _report_section 开关
  while IFS=$'\t' read -r id dir fp name bin requires; do
    [ -x "$dir/toggle" ] || continue
    any=1
    [ "$requires" = "-" ] && requires=""
    # requires 是插件脚本，卡死的插件不能把体检一起拖住
    rc=0
    plugin_toggle_requires "$dir" || rc=$?
    case "$rc" in
      124)
        _bad "$(printf '%-20s %s：requires 超时（>%ss；应只返回依赖清单，不做探测）' "$id" "$name" "$_PLUGIN_TOGGLE_TIMEOUT")" "修 $dir/toggle 的 requires（只输出依赖、快速返回），或暂时 omakase plugin disable $id"
        continue
        ;;
      0) ;;
      *)
        _bad "$(printf '%-20s %s：requires 跑不通' "$id" "$name")" "检查 $dir/toggle 是否可执行且 requires 返回 0（omakase plugin info $id）"
        continue
        ;;
    esac
    if [ -n "$requires" ] && ! _requires_covers "$requires" "$_PLUGIN_TOGGLE_REQUIRES_OUT"; then
      _bad "$(printf '%-20s %s：plugin.conf 的 requires（%s）没有被 toggle requires（%s）覆盖' "$id" "$name" "$requires" "${_PLUGIN_TOGGLE_REQUIRES_OUT:-空}")" "把 plugin.conf requires 的组补进 toggle requires（纯开关两份相同），或删掉多余的 plugin.conf requires"
    fi
    if plugin_deps_missing "$_PLUGIN_TOGGLE_REQUIRES_OUT"; then
      local mark state=""
      [ "$_PLUGIN_TOGGLE_HAS_STATUS" = 1 ] && state="$(plugin_toggle_status "$dir" || true)"
      [ -n "$state" ] || state="$(doctor_plugin_toggle_state "$id")"
      mark="$(doctor_mark "$state")"
      if [ "$mark" = 开 ]; then
        _ok "$(printf '%-20s %s：%s' "$id" "$name" "$mark")"
      else
        _note "$(printf '%-20s %s：%s' "$id" "$name" "$mark")"
      fi
    else
      _bad "$(printf '%-20s %s：缺 %s' "$id" "$name" "$_PLUGIN_MISSING")" "安装缺失依赖：$_PLUGIN_MISSING，或用 omakase plugin disable $id 停用"
    fi
  done < <(doctor_plugin_scan)
  [ "$any" = 1 ] || _detail "  （无）"
}
