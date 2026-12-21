#!/usr/bin/env bash
# ui-theme.sh - `omakase ui-theme` 入口：命令契约、输入准备、主题操作编排

_ui_theme_state_file() {
  if [ -n "${THEME_STATE_FILE:-}" ]; then
    _UI_THEME_STATE_FILE="$THEME_STATE_FILE"
    return
  fi
  import core/path
  local dir
  path.state_dir dir
  _UI_THEME_STATE_FILE="$dir/theme/current"
}

_ui_theme_state_read() {
  _ui_theme_state_file
  REPLY=""
  [ -f "$_UI_THEME_STATE_FILE" ] && IFS= read -r REPLY < "$_UI_THEME_STATE_FILE"
  return 0
}

# 读取 themes/cli 输出的 reload 协议行并并行执行
_ui_theme_run_reloads() {
  local kind ignore app cmd st i failed=0
  local -a pids=() ignores=() apps=() cmds=()
  while IFS=$'\t' read -r kind ignore app cmd; do
    [ "$kind" = reload ] || continue
    sh -c "$cmd" > /dev/null 2>&1 < /dev/null &
    pids+=("$!")
    ignores+=("$ignore")
    apps+=("$app")
    cmds+=("$cmd")
  done
  for i in "${!pids[@]}"; do
    st=0
    wait "${pids[$i]}" || st=$?
    if [ "$st" -ne 0 ] && [ "${ignores[$i]}" != 1 ]; then
      printf '重载失败: %s（%s）\n' "${apps[$i]}" "${cmds[$i]}" >&2
      failed=1
    fi
  done
  return "$failed"
}

ui_theme_cli() {
  args.name "omakase ui-theme"
  args.init "换主题：--list 列主题、--current 看当前、--colors 查调色板、给主题名直接换"
  args.add_options "list" "l" "列出主题，一行一个"
  args.add_options "current" "c" "打印当前主题"
  args.add_options "preview" "p" "打印某个主题预览图的路径；给 all 列出全部（名字<TAB>路径）" "VALUE"
  args.add_options "colors" "C" "打印 colors.toml 路径；位置参数给主题名时查该主题，否则当前（未设取第一个）"
  args.add_options "ARG" "主题名" "要切换到的主题"
  args.process "$@"
  local _args_name
  args.args _args_name
  declare -n pos="$_args_name"

  if args.has "-c" "--current"; then
    _ui_theme_state_read
    [ -n "$REPLY" ] && printf '%s\n' "$REPLY"
    return 0
  fi
  if args.has "-l" "--list" || args.has "-p" "--preview"; then
    exec "$OMAKASE_HOME/themes/cli" "$@"
  fi
  if args.has "-C" "--colors"; then
    if [ "${#pos[@]}" -gt 0 ]; then
      exec "$OMAKASE_HOME/themes/cli" --colors "${pos[0]}"
    fi
    _ui_theme_state_read
    if [ -n "$REPLY" ]; then
      exec "$OMAKASE_HOME/themes/cli" --colors "$REPLY"
    fi
    exec "$OMAKASE_HOME/themes/cli" --colors
  fi
  if [ "${#pos[@]}" -gt 0 ]; then
    local theme="${pos[0]}" family size icon manifest same=0 emit_reload=1
    import config/engine plugin/theme
    omakase_conf_var family ui_font_family
    omakase_conf_var size ui_font_size
    omakase_conf_var icon nerd_font
    manifest="$(plugin_theme_manifest)" || {
      printf '读取插件主题清单失败\n' >&2
      return 1
    }
    export OMAKASE_THEME_INPUTS_READY=1
    export OMAKASE_THEME_FONT_FAMILY="$family"
    export OMAKASE_THEME_FONT_SIZE="$size"
    export OMAKASE_THEME_FONT_ICON="$icon"
    export OMAKASE_THEME_PLUGIN_MANIFEST="$manifest"
    _ui_theme_state_read
    [ "$REPLY" = "$theme" ] && same=1
    [ "${OMAKASE_DRY_RUN:-0}" = 1 ] && emit_reload=0
    local -a apply_args=(--apply "$theme")
    [ "$same" = 1 ] && apply_args+=(--same)
    [ "$emit_reload" = 1 ] && apply_args+=(--emit-reload)
    local out="" rc=0 kind a b c status="" reload_lines=""
    out="$("$OMAKASE_HOME/themes/cli" "${apply_args[@]}")" || rc=$?
    if [ "$rc" -eq 2 ]; then
      import api/notify
      notify_error "主题 '$theme' 不存在，已忽略"
      return 1
    fi
    [ "$rc" -eq 0 ] || return "$rc"
    while IFS=$'\t' read -r kind a b c; do
      case "$kind" in
        status) status="$a" ;;
        reload) reload_lines+="${kind}"$'\t'"${a}"$'\t'"${b}"$'\t'"${c}"$'\n' ;;
      esac
    done <<< "$out"
    case "$status" in
      current) return 0 ;;
      applied) ;;
      *)
        printf '主题渲染返回异常 status：%s\n' "${status:-<空>}" >&2
        return 1
        ;;
    esac
    case "$_UI_THEME_STATE_FILE" in
      */*) mkdir -p "${_UI_THEME_STATE_FILE%/*}" ;;
    esac
    printf '%s\n' "$theme" > "$_UI_THEME_STATE_FILE"
    if [ -n "$reload_lines" ]; then
      # 重载失败由 _ui_theme_run_reloads 逐条报出，不阻断主题切换
      _ui_theme_run_reloads <<< "$reload_lines" || true
    fi
    import api/notify
    notify "已切换到主题: $theme"
    return 0
  fi
  args.show_help >&2
  return 1
}
