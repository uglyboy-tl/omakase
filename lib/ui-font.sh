#!/usr/bin/env bash
# ui-font.sh - 字体：界面字体（local.conf ui_font_family）或终端等宽字体（fontconfig drop-in）
#
# 终端字体只往 monospace 队首 prepend 自己，用户原有的规则与回退链全部保留。

import core/args core/path config/engine api/notify sys/font sys/imagemagick

# 样张缓存目录（同进程求值，不 fork）
path.cache_dir FONT_CACHE_DIR
FONT_PREVIEW_DIR="$FONT_CACHE_DIR/font-preview"
FONT_INDEX="$FONT_PREVIEW_DIR/index"

# 样张要真渲染：缺 ImageMagick 就报错，不静默降级（缺不缺由 `omakase doctor` 体检）
_font_require_magick() {
  sys_imagemagick_available || {
    notify_error "${IMAGEMAGICK_ERROR}"
    return 1
  }
}

# 列出可选字体：<interface|terminal>
font_list() { # <scope>
  sys_font_list "${1:-interface}"
}

font_current() { # <scope>
  local scope="${1:-interface}"
  if [ "$scope" = terminal ]; then
    sys_font_current_monospace
    printf '%s\n' "$REPLY"
    return 0
  fi
  local value=""
  omakase_conf_var value ui_font_family
  printf '%s\n' "$value"
}

_font_validate() {
  sys_font_installed "${1:-}" || {
    notify_error "字体 '$1' 未安装，已忽略"
    return 1
  }
}

# 刷新 fontconfig 缓存，再统一重跑所有可重载目标；失败忽略
_font_reload_terminals() {
  sys_font_cache_refresh || true
  import theme/engine
  theme_reload_targets || true
}

# 按 scope 应用字体：terminal 写 fontconfig drop-in，interface 写配置并重渲染主题
font_apply() { # <scope> <字体>
  local scope="${1:-interface}" font="${2:-}" theme=""
  _font_validate "$font" || return 1
  if [ "$scope" = terminal ]; then
    sys_font_write_dropin "$font" || {
      notify_error "${FONT_ERROR:-写字体配置失败}"
      return 1
    }
    notify "已切换到字体: $font"
    _font_reload_terminals > /dev/null 2>&1 &
    return 0
  fi
  config_set ui_font_family "$font" || {
    notify_error "保存界面字体失败"
    return 1
  }
  theme="$(omakase ui-theme --current 2> /dev/null || true)"
  if [ -n "$theme" ] && ! omakase ui-theme "$theme" > /dev/null; then
    notify_error "界面字体已保存，但主题 '$theme' 重渲染失败"
    return 1
  fi
  notify "已设置界面字体: $font"
}

# 样张缓存：索引文件记 `family<TAB>路径`，文件名带 md5 避免非 ASCII 家族只映射到下划线撞名。
_font_preview_path() { # <字体>：命中写 REPLY
  REPLY=""
  local idx="$FONT_INDEX" family="${1:-}" f p
  [ -r "$idx" ] || return 1
  while IFS=$'\t' read -r f p; do
    [ "$f" = "$family" ] || continue
    [ -f "$p" ] || continue
    REPLY="$p"
    return 0
  done < "$idx"
  return 1
}

# 批量查询「字体<TAB>样张路径」；缺的并行补，每个字体只补一次。
font_previews() { # <scope>
  local scope="${1:-interface}" idx="$FONT_INDEX"
  _font_require_magick || return 1
  local -A have=()
  local f p family
  if [ -r "$idx" ]; then
    while IFS=$'\t' read -r f p; do
      [ -n "$f" ] && [ -f "$p" ] && have["$f"]="$p"
    done < "$idx"
  fi

  local -a missing=()
  while IFS= read -r family; do
    [ -n "$family" ] || continue
    if [ -n "${have[$family]:-}" ]; then
      printf '%s\t%s\n' "$family" "${have[$family]}"
    else
      missing+=("$family")
    fi
  done < <(font_list "$scope")

  [ "${#missing[@]}" -gt 0 ] || return 0
  local jobs="${ROFI_IMAGE_JOBS:-8}" running=0
  for family in "${missing[@]}"; do
    font_preview "$family" > /dev/null 2>&1 &
    running=$((running + 1))
    if [ "$running" -ge "$jobs" ]; then
      wait -n 2> /dev/null || true
      running=$((running - 1))
    fi
  done
  wait 2> /dev/null || true

  for family in "${missing[@]}"; do
    _font_preview_path "$family" && printf '%s\t%s\n' "$family" "$REPLY"
  done
  return 0
}

# 单个样张：命中索引直接返回，否则渲染并记入索引。
font_preview() {
  REPLY=""
  _font_require_magick || return 1
  local family="${1:-}"
  [ -n "$family" ] || return 0

  if _font_preview_path "$family"; then
    return 0
  fi

  local cache_dir="$FONT_PREVIEW_DIR" safe="${family//[!A-Za-z0-9._-]/_}" hash cache_ver cache digest
  mkdir -p "$cache_dir"
  digest="$(printf '%s' "$family" | md5sum)"
  hash="${digest:0:8}"
  cache_ver="v2" # 样张内容变化时递增，使旧缓存失效（索引里的旧行会被跳过）
  cache="$cache_dir/$safe-$hash.$cache_ver.png"

  # 请求的家族必须在命中字体的家族别名列表里，否则 fc-match 会对不存在的字体会退到 Noto 之类
  sys_font_match_file "$family"
  local font_file="$REPLY"
  [ -n "$font_file" ] || return 0

  # 字体本身缺的字形会留白
  local icons sample tmp
  icons=$'\uf015 \uf07b \uf121 \uf0ad \ue0b0 \ue0b2'
  sample="ABCDEFGHIJKLMNO
PQRSTUVWXYZ abcdefg
hijklmnopqrstuvwxyz
0123456789 !\$&*()[]{}@#
中文预览：天地玄黄 你好世界
图标：$icons
等宽：ilI1|O0 <> {}"

  tmp="$cache.$$.png"
  if sys_imagemagick_run -size 900x560 -gravity center -font "$font_file" -pointsize 46 \
    xc:white -fill black -annotate +0+0 "$sample" "$tmp" 2> /dev/null; then
    mv -f "$tmp" "$cache"
    printf '%s\t%s\n' "$family" "$cache" >> "$FONT_INDEX"
    REPLY="$cache"
  else
    rm -f "$tmp"
  fi
  return 0
}

font_cli() {
  args.init "换字体：--list 列字体、--current 看当前、--preview 查样张；按 --scope 切换字体"
  args.add_options "available" "" "检查字体能力是否可用（fontconfig）"
  args.add_options "list" "l" "列出可选字体（interface 为非等宽家族，terminal 为等宽字体）"
  args.add_options "current" "c" "打印当前字体"
  args.add_options "preview" "p" "打印某个字体样张的图片路径；all 为保留值（批量输出「字体<TAB>路径」）" "VALUE"
  args.add_options "scope" "" "字体范围：interface（界面字体，默认）| terminal（终端等宽字体）" "VALUE"
  args.add_options "ARG" "字体名" "要切换到的字体"
  args.process "$@"
  local _args_name preview_arg="" scope="interface"
  args.args _args_name
  declare -n pos="$_args_name"
  args.get.into scope "--scope" || true

  if args.has "--available"; then
    sys_font_available
    return
  fi
  if ! sys_font_available; then
    notify_error "${FONT_ERROR}"
    return 1
  fi

  # 字体域特有：scope 决定查询与切换的字体范围
  case "$scope" in
    interface | terminal) ;;
    *)
      printf '未知字体范围：%s（interface | terminal）\n' "$scope" >&2
      return 1
      ;;
  esac

  if args.has "-c" "--current"; then
    font_current "$scope"
    return
  fi
  if args.has "-l" "--list"; then
    font_list "$scope"
    return
  fi
  if args.has "-p" "--preview"; then
    args.get.into preview_arg "-p" "--preview"
    if [ "$preview_arg" = all ]; then
      font_previews "$scope" || return 1
    else
      font_preview "$preview_arg" || return 1
      if [ -n "${REPLY:-}" ]; then printf '%s\n' "$REPLY"; fi
    fi
    return 0
  fi

  # 字体域特有：切换字体
  if [ "${#pos[@]}" -gt 0 ]; then
    font_apply "$scope" "${pos[0]}"
    return
  fi
  args.show_help >&2
  return 1
}
