#!/usr/bin/env bash
# fzf.sh - TUI 界面适配器：fzf 选择器、预览、查看器、加载进度条
# 只由 ui.sh 按后端名加载；业务层不直接调用这里。

FZF_IMG_PREVIEW="$OMAKASE_HOME/menu/backends/fzf/fzf-preview.sh"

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

fzf_clear_kitty_images() {
  local seq=$'\e_Ga=d,d=A\e\\'
  if [ -n "${TMUX:-}" ]; then
    seq=$'\ePtmux;'${seq//$'\e'/$'\e\e'}$'\e\\'
  fi
  printf '%s' "$seq" >&2
}

fzf_supports() {
  case "${1:-}" in
    preview) return 0 ;;
    *) return 1 ;;
  esac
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

  local preview=0 clear_preview=""
  if [[ -n "$image_cmd" && -x "$FZF_IMG_PREVIEW" ]]; then
    preview=1
    if fzf_kitty_graphics_supported; then
      clear_preview="printf '\\033_Ga=d,d=A\\033\\\\'; "
    fi
    fzf_args+=(--preview "${clear_preview}${FZF_IMG_PREVIEW} \"\$($image_cmd)\"" --preview-window "$preview_window")
  else
    fzf_args+=(--no-preview)
  fi

  # ← 返回上一级，→ 等于回车；Esc 用 --expect 捕获，与 rofi 一样退出整个菜单栈
  fzf_args+=(--bind "left:abort,right:accept")

  [[ -n "$header" ]] && fzf_args+=(--header "$header")
  [[ $selected_row -gt 0 ]] && fzf_args+=(--bind "load:pos:$((selected_row + 1))")
  local expect="esc"
  [ "$UI_SELECT_RESET" = 1 ] && expect="esc,alt-r"
  fzf_args+=(--expect="$expect")

  local result rc=0
  result=$(fzf "${fzf_args[@]}" <<< "$data") || rc=$?
  if [ "$preview" = 1 ] && fzf_kitty_graphics_supported; then
    fzf_clear_kitty_images
  fi
  [ "$rc" -eq 0 ] || return "$rc"
  local key="${result%%$'\n'*}"
  [ "$key" = esc ] && return "$UI_EXIT_ALL"
  [ "$UI_SELECT_RESET" = 1 ] && [ "$key" = alt-r ] && return "$UI_RESET"
  if [[ "$result" == *$'\n'* ]]; then
    result="${result#*$'\n'}"
  else
    result=""
  fi
  printf '%s\n' "$result"
}

fzf_show() { # <文件> <提示> [字号]（字号不用：fzf 查看器直接输出终端 ANSI，不依赖主题色）
  local file="$1" prompt="$2"
  local quoted_file placeholder="(预览) - Esc 退出，← 返回"
  printf -v quoted_file '%q' "$file"

  local result rc=0
  result=$(
    fzf \
      --prompt "$prompt " \
      --height 100% \
      --border \
      --no-sort \
      --no-input \
      --preview "cat -- $quoted_file 2>/dev/null" \
      --preview-window "up:92%:wrap" \
      --bind "left:abort,right:accept" \
      --expect=esc \
      <<< "$placeholder" 2> /dev/null
  ) || rc=$?
  [ "${result%%$'\n'*}" = esc ] && return "$UI_EXIT_ALL"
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
