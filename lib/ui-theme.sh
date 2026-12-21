#!/usr/bin/env bash
# ui-theme.sh - `omakase ui-theme` 入口：命令契约、主题查询、状态与重载编排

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

# 并行执行重载协议行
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

theme_current() {
  _ui_theme_state_read
  if [ -n "$REPLY" ]; then
    printf '%s\n' "$REPLY"
  fi
  return 0
}

theme_previews() {
  local theme
  while IFS= read -r theme; do
    theme_preview "$theme"
    if [ -n "$REPLY" ]; then
      printf '%s\t%s\n' "$theme" "$REPLY"
    fi
  done < <(theme_list)
}

ui_theme_cli() {
  args.name "omakase ui-theme"
  args.init "换主题：--list 列主题、--current 看当前、--colors-file 查 colors.toml、给主题名直接换"
  args.add_options "list" "l" "列出主题，一行一个"
  args.add_options "current" "c" "打印当前主题"
  args.add_options "preview" "p" "打印某个主题预览图的路径；给 all 列出全部（名字<TAB>路径）" "VALUE"
  args.add_options "colors-file" "C" "打印 colors.toml 路径；位置参数给主题名时查该主题，否则当前（未设取第一个）"
  args.add_options "ARG" "主题名" "要切换到的主题"
  args.process "$@"
  local _args_name preview_arg=""
  args.args _args_name
  declare -n pos="$_args_name"

  if args.has "-c" "--current"; then
    theme_current
    return
  fi

  import theme/engine

  if args.has "-l" "--list"; then
    theme_list
    return
  fi
  if args.has "-p" "--preview"; then
    args.get.into preview_arg "-p" "--preview"
    if [ "$preview_arg" = all ]; then
      theme_previews
      return
    fi
    theme_preview "$preview_arg"
    if [ -n "$REPLY" ]; then
      printf '%s\n' "$REPLY"
    fi
    return 0
  fi

  # 主题域特有：查 colors 文件、切换主题
  if args.has "-C" "--colors-file"; then
    local colors_theme="${pos[0]:-}"
    if [ -z "$colors_theme" ]; then
      _ui_theme_state_read
      colors_theme="$REPLY"
    fi
    if [ -z "$colors_theme" ]; then
      IFS= read -r colors_theme < <(theme_list) || true
    fi
    [ -n "$colors_theme" ] || return 1
    theme_dir "$colors_theme" || return 1
    printf '%s\n' "$REPLY/colors.toml"
    return 0
  fi
  if [ "${#pos[@]}" -gt 0 ]; then
    local theme="${pos[0]}" same=0 emit_reload=1 sig=""
    if ! theme_dir "$theme"; then
      import api/notify
      notify_error "主题 '$theme' 不存在，已忽略"
      return 1
    fi
    [ "${OMAKASE_DRY_RUN:-0}" = 1 ] && emit_reload=0
    _ui_theme_state_read
    [ "$REPLY" = "$theme" ] && same=1
    if [ "$same" = 1 ]; then
      if theme_render_signature "$theme"; then
        sig="$REPLY"
      fi
      if theme_outputs_current "$theme" "$sig"; then
        return 0
      fi
    fi
    theme_render_outputs "$theme" "$sig" || return 1
    case "$_UI_THEME_STATE_FILE" in
      */*) mkdir -p "${_UI_THEME_STATE_FILE%/*}" ;;
    esac
    printf '%s\n' "$theme" > "$_UI_THEME_STATE_FILE"
    if [ "$emit_reload" = 1 ] && theme_render_targets > /dev/null; then
      local line app reload ignore reload_lines=""
      for line in "${_THEME_RENDER_TARGETS[@]}"; do
        IFS='|' read -r app _ _ reload _ <<< "$line"
        [ -n "$reload" ] || continue
        command -v "${reload%% *}" > /dev/null 2>&1 || continue
        case "$reload" in
          pkill* | fcitx5-remote*) ignore=1 ;;
          *) ignore=0 ;;
        esac
        reload_lines+=$'reload\t'"$ignore"$'\t'"$app"$'\t'"$reload"$'\n'
      done
      [ -z "$reload_lines" ] || _ui_theme_run_reloads <<< "$reload_lines" || true
    fi
    import api/notify
    notify "已切换到主题: $theme"
    return 0
  fi
  args.show_help >&2
  return 1
}
