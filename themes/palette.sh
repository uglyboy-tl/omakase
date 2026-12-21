#!/usr/bin/env bash
# palette.sh - 主题声明与查询：主题在哪、用哪些模板、产物落哪、这批产物的指纹
#
# 只读；doctor 与 render.sh / cli 共用，渲染执行在 render.sh。
# 约定：单值查询写 REPLY（不 fork），成功 0 / 失败 1；清单/校验和直接打印，
# 其中 render_targets 同时把清单缓存进 _RENDER_TARGETS 给本进程用。
# 显式 source import.sh：它建好去重表，否则 `import` 会落到 PATH 里的同名程序上
# （Debian 的 ImageMagick 就有一个叫 `import`，细节见 lib/core/import.sh 的警告）。

source "${BASH_SOURCE[0]%/*}/../lib/core/import.sh"
import core/path

# 同进程求值拿路径，不开 $( )
path.config_dir THEMES_CONFIG_DIR
path.state_dir THEMES_STATE_DIR

# 圆角是设计常量：窗口外框交给 picom，只剩输入栏/菜单项这类窗口内部元素要用它，
# 和 picom 的 corner-radius 保持同一个值就统一了。
_RENDER_CORNER_RADIUS=10

# 注入值（字体/尺寸/图标）：由调用方通过环境变量传入
_RENDER_FONT_FAMILY=""
_RENDER_FONT_SIZE=""
_RENDER_FONT_ICON=""
_RENDER_FONTS_LOADED=0

# 仓库与用户两层：同名主题用户目录整只覆盖仓库那份
OMAKASE_THEMES_DIR="${OMAKASE_THEMES_DIR:-$OMAKASE_HOME/themes}"
THEMES_USER_DIR="${THEMES_USER_DIR:-$THEMES_CONFIG_DIR/themes}"
THEMES_USER_DIR="${THEMES_USER_DIR%/}"
COLORS_DIR="$OMAKASE_THEMES_DIR/colors"
TEMPLATES_DIR="$OMAKASE_THEMES_DIR/templates"
RENDER_CONF_FILE="${RENDER_CONF_FILE:-$OMAKASE_THEMES_DIR/render.conf}"
# shellcheck disable=SC2034  # render.sh 与 cli 消费
STATE_DIR="$THEMES_STATE_DIR"

_themes_require_inputs() {
  [ "${OMAKASE_THEME_INPUTS_READY:-0}" = 1 ] || {
    printf '缺少主题渲染输入（需由调用方注入 OMAKASE_THEME_INPUTS_READY）\n' >&2
    return 1
  }
}

# 渲染输入里的配置值（字体/尺寸/图标）：由调用方注入
render_fonts_load() {
  [ "$_RENDER_FONTS_LOADED" = 1 ] && return 0
  _themes_require_inputs || return 1
  _RENDER_FONT_FAMILY="${OMAKASE_THEME_FONT_FAMILY:-}"
  _RENDER_FONT_SIZE="${OMAKASE_THEME_FONT_SIZE:-}"
  _RENDER_FONT_ICON="${OMAKASE_THEME_FONT_ICON:-}"
  _RENDER_FONTS_LOADED=1
}

theme_dir() { # <名字>：用户层优先，结果写 REPLY
  local d
  REPLY=""
  case "${1:-}" in '' | */* | *..*) return 1 ;; esac
  for d in "$THEMES_USER_DIR/colors/$1" "$COLORS_DIR/$1"; do
    [ -f "$d/colors.toml" ] || continue
    REPLY="$d"
    return 0
  done
  return 1
}

# 仓库与用户两层合并；同名只列一次（谁的生效由 theme_dir 决定）
theme_names() {
  local dir sub
  for dir in "$COLORS_DIR" "$THEMES_USER_DIR/colors"; do
    [ -d "$dir" ] || continue
    for sub in "$dir"/*/; do
      [ -f "${sub}colors.toml" ] || continue
      sub="${sub%/}"
      printf '%s\n' "${sub##*/}"
    done
  done | sort -u
}

theme_preview() { # <名字>：预览图路径，用户目录没有则回落仓库同名主题；结果写 REPLY
  local file
  REPLY=""
  theme_dir "${1:-}" || return 0
  for file in "$REPLY/preview.jpg" "$COLORS_DIR/${1:-}/preview.jpg"; do
    [ -f "$file" ] || continue
    REPLY="$file"
    return 0
  done
  REPLY=""
}

# 模板路径：用户模板优先于仓库；插件声明的模板是绝对路径（相对名不认，
# 避免命中当前目录的同名文件）。结果写 REPLY，找不到返回 1
render_template_path() { # <模板名>
  local tmpl="$1" candidate
  REPLY=""
  [ -n "$tmpl" ] || return 1
  if [ "${tmpl#/}" != "$tmpl" ]; then
    [ -f "$tmpl" ] || return 1
    REPLY="$tmpl"
    return 0
  fi
  for candidate in "$THEMES_USER_DIR/templates/$tmpl" "$TEMPLATES_DIR/$tmpl" "$OMAKASE_HOME/$tmpl"; do
    [ -f "$candidate" ] || continue
    REPLY="$candidate"
    return 0
  done
  return 1
}

# 输出路径：`data:` 前缀相对 XDG_DATA_HOME，其余相对 XDG_CONFIG_HOME（沙盒就设这两个）；结果写 REPLY
render_dest() { # <声明里的输出路径>
  case "$1" in
    data:*) REPLY="${XDG_DATA_HOME:-$HOME/.local/share}/${1#data:}" ;;
    *) REPLY="${XDG_CONFIG_HOME:-$HOME/.config}/$1" ;;
  esac
}

# 追加一份 render.conf：`应用|模板|输出|重载|标记`，模板列加前缀
_render_conf_append() { # <数组名> <conf 文件> <模板前缀>
  local -n _rows="$1"
  local app tmpl out reload flags
  while IFS='|' read -r app tmpl out reload flags; do
    case "$app" in '' | '#'*) continue ;; esac
    [ -n "$tmpl" ] && [ -n "$out" ] || continue
    _rows+=("$app|$3$tmpl|$out|$reload|$flags")
  done < "$2"
}

# 插件提供的主题渲染输入：digest + active 插件的 render.conf 目标
_THEMES_PLUGIN_MANIFEST_LOADED=0
_THEMES_PLUGIN_DIGEST=""
_THEMES_PLUGIN_RENDER_TARGETS=()
_themes_plugin_manifest_parse() {
  local kind payload
  local -a targets=()
  _THEMES_PLUGIN_DIGEST=""
  while IFS=$'\t' read -r kind payload; do
    case "$kind" in
      digest) _THEMES_PLUGIN_DIGEST="$payload" ;;
      target) [ -n "$payload" ] && targets+=("$payload") ;;
    esac
  done
  _THEMES_PLUGIN_RENDER_TARGETS=("${targets[@]}")
  _THEMES_PLUGIN_MANIFEST_LOADED=1
}

_themes_plugin_manifest_load() {
  [ "$_THEMES_PLUGIN_MANIFEST_LOADED" = 1 ] && return 0
  _themes_require_inputs || return 1
  local manifest="${OMAKASE_THEME_PLUGIN_MANIFEST:-}"
  _themes_plugin_manifest_parse <<< "$manifest"
}

# 解析全部渲染声明：填 _RENDER_TARGETS（给本进程），并打印一份（给 doctor 与测试）
_RENDER_TARGETS=()
_RENDER_TARGETS_LOADED=0
render_targets() {
  if [ "$_RENDER_TARGETS_LOADED" = 0 ]; then
    [ -f "$RENDER_CONF_FILE" ] || return 1
    _themes_plugin_manifest_load || return 1
    local -a parsed=()
    _render_conf_append parsed "$RENDER_CONF_FILE" ""
    # 插件自带的声明：目标已由插件层按 active 范围展开为绝对模板路径
    local line
    if [ "${#_THEMES_PLUGIN_RENDER_TARGETS[@]}" -gt 0 ]; then
      for line in "${_THEMES_PLUGIN_RENDER_TARGETS[@]}"; do
        parsed+=("$line")
      done
    fi
    _RENDER_TARGETS=("${parsed[@]}")
    _RENDER_TARGETS_LOADED=1
  fi
  [ "${#_RENDER_TARGETS[@]}" -gt 0 ] || return 0
  printf '%s\n' "${_RENDER_TARGETS[@]}"
}

# 渲染签名：声明 / 注入值 / 模板 / 调色板 / 引擎代码的校验和，用来判断磁盘上的产物是否过期。
# 给主题名只算那一份调色板：增删别的主题不该让当前产物过期。
render_signature() { # [主题名]
  render_fonts_load || return 1
  local had_nullglob=0
  shopt -q nullglob && had_nullglob=1
  shopt -s nullglob
  # 只扫主题模板目录一层子目录（templates/rofi/*.tpl）；插件模板由 manifest digest 纳入
  local -a tpls=("$TEMPLATES_DIR"/*.tpl "$TEMPLATES_DIR"/*/*.tpl
    "$THEMES_USER_DIR"/templates/*.tpl "$THEMES_USER_DIR"/templates/*/*.tpl)
  local -a palettes=()
  if [ -n "${1:-}" ] && theme_dir "$1"; then
    palettes=("$REPLY/colors.toml")
  else
    palettes=("$COLORS_DIR"/*/colors.toml "$THEMES_USER_DIR"/colors/*/colors.toml)
  fi
  [ "$had_nullglob" = 1 ] || shopt -u nullglob

  # 模板缺失说明安装不完整，交给调用方报错，别在这里产出可疑签名
  [ "${#tpls[@]}" -gt 0 ] || return 1
  _themes_plugin_manifest_load || return 1

  {
    cat "$RENDER_CONF_FILE" 2> /dev/null
    printf 'plugin-render:%s\n' "$_THEMES_PLUGIN_DIGEST"
    # 注入型输入：模板里的字体/圆角不来自 colors.toml，改了它们产物就变
    printf '%s\n' "$_RENDER_FONT_FAMILY" "$_RENDER_FONT_SIZE" "$_RENDER_CORNER_RADIUS" "$_RENDER_FONT_ICON"
    # 引擎代码也算输入：改派生规则或替换逻辑等于改产物
    cat "$OMAKASE_HOME"/themes/{palette.sh,render.sh,cli} \
      "$OMAKASE_HOME"/themes/python/render_theme.py 2> /dev/null
    cat "${tpls[@]}" "${palettes[@]}" 2> /dev/null
  } | cksum | cut -d' ' -f1
}
