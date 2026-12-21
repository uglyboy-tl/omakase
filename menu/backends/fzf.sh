#!/usr/bin/env bash
# fzf.sh - TUI 界面适配器：fzf 选择器、预览、查看器、加载进度条
# 只由 ui.sh 按后端名加载；业务层不直接调用这里。

FZF_IMG_PREVIEW="$OMAKASE_HOME/menu/python/image_preview.py"

fzf_kitty_graphics_supported() {
  [ -n "${GHOSTTY_RESOURCES_DIR:-}" ] || [ -n "${KITTY_WINDOW_ID:-}" ] && return 0
  case "${TERM:-}" in
    *kitty* | *ghostty*) return 0 ;;
  esac
  case "${TERM_PROGRAM:-}" in
    ghostty | WezTerm | wezterm) return 0 ;;
  esac
  if [ -n "${TMUX:-}" ] && command -v tmux > /dev/null 2>&1; then
    case "$(tmux display-message -p '#{client_termname}' 2> /dev/null)" in
      *kitty* | *ghostty* | *wezterm*) return 0 ;;
    esac
  fi
  return 1
}

fzf_supports() {
  return 1
}

fzf_format_row() {
  printf '%s：%s\n' "${1:-}" "${2:-}"
}

fzf_select() {
  _ui_parse_select "$@"
  local prompt="$UI_SELECT_PROMPT" header="$UI_SELECT_HEADER" data="$UI_SELECT_DATA"
  local selected="$UI_SELECT_SELECTED" height="$UI_SELECT_HEIGHT"
  local image_cmd="$UI_SELECT_IMAGE_CMD" preview_window="$UI_SELECT_PREVIEW_WINDOW"

  local selected_row=0
  if [[ -n "$selected" && -n "$data" ]]; then
    ui_index_of selected_row "$data" "$selected"
  fi

  local fzf_args=(
    --prompt "$prompt"
    --height "$height"
    --border
  )

  if [[ -n "$image_cmd" && -x "$FZF_IMG_PREVIEW" ]] && fzf_kitty_graphics_supported; then
    fzf_args+=(--preview "${FZF_IMG_PREVIEW} \"\$($image_cmd)\"" --preview-window "$preview_window")
  else
    fzf_args+=(--no-preview)
  fi

  # 左右方向键：→ 等于回车(接受)，← 等于 Esc(取消)
  fzf_args+=(--bind "left:abort,right:accept")

  [[ -n "$header" ]] && fzf_args+=(--header "$header")
  [[ $selected_row -gt 0 ]] && fzf_args+=(--bind "load:pos:$((selected_row + 1))")
  [ "$UI_SELECT_RESET" = 1 ] && fzf_args+=(--expect=alt-r)

  local result
  result=$(fzf "${fzf_args[@]}" <<< "$data") || return $?
  if [ "$UI_SELECT_RESET" = 1 ]; then
    local key="${result%%$'\n'*}"
    [ "$key" = alt-r ] && return "$UI_RESET"
    result="${result#*$'\n'}"
  fi
  printf '%s\n' "$result"
}

fzf_show() { # <文件> <提示>
  local file="$1" prompt="$2"
  local converter="$OMAKASE_HOME/menu/python/ansi_to_ansi.py"
  local colors_file quoted_file placeholder="(预览) - 按 Esc/← 返回"
  colors_file="$(_ui_colors_file)"
  printf -v quoted_file '%q' "$file"

  local rc=0
  fzf \
    --prompt "$prompt " \
    --height 100% \
    --border \
    --no-sort \
    --no-input \
    --preview "python3 $(printf '%q' "$converter") --colors $(printf '%q' "$colors_file") < $quoted_file 2>/dev/null" \
    --preview-window "up:92%:wrap" \
    --bind "left:abort,right:accept,esc:abort" \
    <<< "$placeholder" > /dev/null 2>&1 || rc=$?
  case "$rc" in
    0 | 1 | 130) return 0 ;;
    *) return "$rc" ;;
  esac
}

fzf_loading() { # <提示> <pid> <fd>
  local prompt="$1" pid="$2" fd="$3" width=10 frame=0 fill i bar
  [ -t 2 ] || return 0
  while kill -0 "$pid" 2> /dev/null; do
    fill=$((frame % (width + 1)))
    bar=""
    for ((i = 0; i < width; i++)); do
      if [ "$i" -lt "$fill" ]; then bar+="#"; else bar+="."; fi
    done
    printf '\r\033[K%s [%s]' "$prompt" "$bar" >&2
    _ui_tick "$fd" 0.1
    frame=$((frame + 1))
  done
  printf '\r\033[K' >&2
}
