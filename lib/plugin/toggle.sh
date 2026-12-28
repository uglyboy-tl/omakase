#!/usr/bin/env bash
# plugin/toggle.sh - 插件开关：状态读写、列表、登录重放、toggle requires/status 协议
#
# 列表由 `plugin menu --toggles` 调用；开关动作在 `plugin toggle`。
# 不加载 config/path/run；列表的 requires 并行执行并带 0.1s 超时。

import plugin/registry plugin/deps

# requires 只应快速返回依赖清单，不做探测/网络/设备查询；超时的当作实现不合规
_PLUGIN_TOGGLE_TIMEOUT="${TOGGLE_REQUIRES_TIMEOUT:-0.1}"
# status 可能查硬件（bluetoothctl/nmcli/xinput），卡住不能拖死 doctor/后台刷新
_PLUGIN_TOGGLE_STATUS_TIMEOUT="${TOGGLE_STATUS_TIMEOUT:-2}"
declare -g _PLUGIN_TOGGLE_REQUIRES_OUT="" _PLUGIN_TOGGLE_HAS_STATUS=0

_TOGGLE_OK_MARK="__OMAKASE_TOGGLE_OK__"
# 真实状态后台同步的最小间隔（秒）：--list 频繁打开时不要每次都查硬件
TOGGLE_SYNC_SECONDS="${TOGGLE_SYNC_SECONDS:-300}"
[[ $TOGGLE_SYNC_SECONDS =~ ^[0-9]+$ ]] || TOGGLE_SYNC_SECONDS=300

declare -g _TOGGLE_STATE="" _TOGGLE_MISSING=""

# <插件目录>：跑 toggle requires，依赖写 _PLUGIN_TOGGLE_REQUIRES_OUT，返回它的退出码（124 = 超时）
# requires 输出里的 @status 是能力标记：剥离后置 _PLUGIN_TOGGLE_HAS_STATUS=1（表示支持 toggle status）
# 需要在进程替换里并行的调用方（_toggle_list、plugin_validate）仍自己内联写
plugin_toggle_requires() {
  local rc=0 raw out="" tok
  _PLUGIN_TOGGLE_HAS_STATUS=0
  raw="$(timeout "$_PLUGIN_TOGGLE_TIMEOUT" "$1/toggle" requires < /dev/null 2> /dev/null)" || rc=$?
  for tok in $raw; do
    case "$tok" in
      @status) _PLUGIN_TOGGLE_HAS_STATUS=1 ;;
      *) out="${out:+${out} }$tok" ;;
    esac
  done
  _PLUGIN_TOGGLE_REQUIRES_OUT="$out"
  return "$rc"
}

# <插件目录>：跑 toggle status 真实状态；输出 0|1 并返回 0，否则返回 1（调用方先确认 requires 声明了 @status）
plugin_toggle_status() {
  local out
  [ -x "$1/toggle" ] || return 1
  out="$(timeout "$_PLUGIN_TOGGLE_STATUS_TIMEOUT" "$1/toggle" status < /dev/null 2> /dev/null)" || return 1
  case "$out" in
    0 | 1)
      printf '%s\n' "$out"
      return 0
      ;;
  esac
  return 1
}

# 读状态到 _TOGGLE_STATE（没有文件或非 1 都算 0）
_toggle_read_state() {
  local f="$_PLUGIN_STATE_DIR/$1.toggle"
  _TOGGLE_STATE=0
  if [ -f "$f" ] && read -r _TOGGLE_STATE < "$f" && [ "$_TOGGLE_STATE" = 1 ]; then
    _TOGGLE_STATE=1
  else
    _TOGGLE_STATE=0
  fi
}

# 执行 toggle requires 并检查依赖；结果写 _TOGGLE_MISSING（空格分隔）
# 调用方先 plugin_find（_PLUGIN_DIR 就绪）。机器环境会变（包被卸、服务没起），
# 所以运行期仍查一次；requires 契约是快速返回，慢脚本按超时当作检查失败
_toggle_check_deps() {
  local rc=0
  _TOGGLE_MISSING=""
  if [ ! -x "$_PLUGIN_DIR/toggle" ]; then
    _TOGGLE_MISSING="没有可执行的 toggle"
    return 1
  fi
  plugin_toggle_requires "$_PLUGIN_DIR" || rc=$?
  if [ "$rc" = 124 ]; then
    _TOGGLE_MISSING="requires 超时（>${_PLUGIN_TOGGLE_TIMEOUT}s）"
    return 1
  fi
  if [ "$rc" != 0 ]; then
    _TOGGLE_MISSING="requires 跑不通"
    return 1
  fi
  [ -n "$_PLUGIN_TOGGLE_REQUIRES_OUT" ] || return 0
  plugin_deps_missing "$_PLUGIN_TOGGLE_REQUIRES_OUT" || {
    _TOGGLE_MISSING="$_PLUGIN_MISSING"
    return 1
  }
  return 0
}

# <id> <0|1> [settle]：校验 → 执行 toggle → 写状态
_toggle_set() {
  local id="$1" state="$2" settle="${3:-}" f out
  case "$state" in
    0 | 1) ;;
    *)
      printf '开关 %s 只能设 0 或 1\n' "$id" >&2
      return 1
      ;;
  esac
  if ! plugin_find "$id"; then
    printf '未知插件：%s\n' "$id" >&2
    return 1
  fi
  f="$_PLUGIN_DIR/toggle"
  if [ ! -x "$f" ]; then
    printf '%s 不是开关（%s 里没有可执行的 toggle）\n' "$id" "$_PLUGIN_DIR" >&2
    return 1
  fi

  if [ "$state" = 1 ]; then
    plugin_require_enabled "$id" || return 1
    plugin_field depends
    if [ -n "$_PLUGIN_FIELD" ] && ! plugin_depends_missing "$_PLUGIN_FIELD"; then
      printf '开关 %s 缺插件依赖：%s\n' "$id" "$_PLUGIN_DEPENDS_MISSING" >&2
      return 1
    fi
    if ! _toggle_check_deps; then
      printf '开关 %s 缺依赖：%s\n' "$id" "$_TOGGLE_MISSING" >&2
      return 1
    fi
  fi

  if ! out="$("$f" "$state" ${settle:+"$settle"} 2>&1)"; then
    printf '开关 %s 应用失败：%s\n' "$id" "${out:-无输出}" >&2
    return 1
  fi
  mkdir -p "$_PLUGIN_STATE_DIR"
  printf '%s\n' "$state" > "$_PLUGIN_STATE_DIR/$id.toggle"
}

_toggle_flip() {
  _toggle_read_state "$1"
  if [ "$_TOGGLE_STATE" = 1 ]; then
    _toggle_set "$1" 0
  else
    _toggle_set "$1" 1
  fi
}

# <id> <dir>：后台查一次真实状态并回写 .toggle；有间隔节流，同 id 已有查询在跑也会被时间戳挡掉
_toggle_refresh_bg() {
  local id="$1" dir="$2" sync now last=0
  sync="$_PLUGIN_STATE_DIR/.$id.sync"
  printf -v now '%(%s)T' -1
  [ -r "$sync" ] && read -r last < "$sync"
  [[ $last =~ ^[0-9]+$ ]] || last=0
  if [ "$now" -lt "$last" ]; then last=0; fi
  [ $((now - last)) -ge "$TOGGLE_SYNC_SECONDS" ] || return 0
  mkdir -p "$_PLUGIN_STATE_DIR" || return 0
  printf '%s\n' "$now" > "$sync" || return 0
  (
    local f="$_PLUGIN_STATE_DIR/$id.toggle" before="" after="" out tmp
    if [ -f "$f" ]; then before="$(< "$f")"; fi
    out="$(plugin_toggle_status "$dir")" || exit 0
    if [ -f "$f" ]; then after="$(< "$f")"; fi
    [ "$after" = "$before" ] || exit 0
    tmp="$(mktemp "${f}.XXXXXX")" || exit 0
    if printf '%s\n' "$out" > "$tmp" && mv -f "$tmp" "$f"; then :; else rm -f "$tmp"; fi
  ) < /dev/null > /dev/null 2>&1 &
}

# 开关列表（由 plugin menu --toggles 调用）：glob 所有 toggle → 并行执行 requires 过滤 → 输出 id<TAB>name<TAB>0|1
_toggle_list() {
  local id dir fp name depends
  local -a ids=() names=() dirs=()
  while IFS=$'\t' read -r id dir fp _ _ depends _ name _; do
    [ -x "$dir/toggle" ] || continue
    plugin_is_first_party "$id" "$fp" || plugin_enabled "$id" || continue
    [ "$depends" = "-" ] && depends=""
    if [ -n "$depends" ] && ! plugin_depends_missing "$depends"; then continue; fi
    [ "$name" = "-" ] && name=""
    ids+=("$id")
    names+=("${name:-$id}")
    dirs+=("$dir")
  done < <(plugin_scan_dirs)
  [ "${#ids[@]}" -gt 0 ] || return 0

  # 并行执行 requires；子 shell 正常跑完才写完成标记，被 timeout 杀掉就没有标记
  local i fd line ok has_status tok
  local -a fds=() raw=() deps=()
  for i in "${!ids[@]}"; do
    exec {fd}< <(
      timeout "$_PLUGIN_TOGGLE_TIMEOUT" "${dirs[i]}/toggle" requires < /dev/null 2> /dev/null
      [ "$?" = 0 ] && printf '%s\n' "$_TOGGLE_OK_MARK"
    )
    fds+=("$fd")
    unset fd
  done

  for i in "${!ids[@]}"; do
    fd="${fds[i]}"
    mapfile -t raw <&"$fd"
    exec {fd}<&-
    ok=0
    local joined=""
    for line in "${raw[@]}"; do
      if [ "$line" = "$_TOGGLE_OK_MARK" ]; then
        ok=1
      else
        joined="${joined:+$joined }$line"
      fi
    done
    [ "$ok" = 1 ] || continue
    has_status=0
    deps=()
    for tok in $joined; do
      case "$tok" in
        @status) has_status=1 ;;
        *) deps+=("$tok") ;;
      esac
    done
    plugin_deps_ok "${deps[@]}" || continue
    _toggle_read_state "${ids[i]}"
    [ "$has_status" = 1 ] && _toggle_refresh_bg "${ids[i]}" "${dirs[i]}"
    printf '%s\t%s\t%s\n' "${ids[i]}" "${names[i]}" "$_TOGGLE_STATE"
  done
}

# --apply-all [settle]：读所有 <id>.toggle，内容为 1 的并行重放 toggle 1
# 仅重放第一方或已启用插件；disabled/未知插件的残留状态不进入登录生命周期
plugin_toggle_apply_all() { # [settle]
  local settle="${1:-}" f id v
  local -a pids=()
  for f in "$_PLUGIN_STATE_DIR"/*.toggle; do
    [ -f "$f" ] || continue
    read -r v < "$f" || continue
    [ "$v" = 1 ] || continue
    id="${f##*/}"
    id="${id%.toggle}"
    plugin_find "$id" || continue
    plugin_is_first_party "$id" "$_PLUGIN_FIRST_PARTY" || plugin_enabled "$id" || continue
    plugin_field depends
    if [ -n "$_PLUGIN_FIELD" ] && ! plugin_depends_missing "$_PLUGIN_FIELD"; then continue; fi
    [ -x "$_PLUGIN_DIR/toggle" ] || continue
    ("$_PLUGIN_DIR/toggle" 1 ${settle:+"$settle"} > /dev/null 2>&1 || true) &
    pids+=("$!")
  done
  [ "${#pids[@]}" -gt 0 ] && wait "${pids[@]}" 2> /dev/null
  return 0
}

plugin_toggle_cli() {
  args.init "开关：--apply-all [settle] 重放、给 id [0|1] 翻转或设值"
  args.add_options "apply-all" "" "把所有状态为 1 的开关重放一遍（登录时用）"
  args.add_options "ARG" "<id> [0|1]" "开关 id；第二个参数不给则翻转"
  args.process "$@"
  local _args_name
  args.args _args_name
  declare -n pos="$_args_name"

  if args.has "--apply-all"; then
    plugin_toggle_apply_all "${pos[0]:-}"
    return 0
  fi

  case "${#pos[@]}" in
    1) _toggle_flip "${pos[0]}" ;;
    2) _toggle_set "${pos[0]}" "${pos[1]}" ;;
    *)
      printf '用法: omakase plugin toggle --apply-all [settle] | <id> [0|1]\n' >&2
      return 1
      ;;
  esac
}
