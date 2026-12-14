#!/usr/bin/env bash
# palette.sh - 主题声明与路径：主题在哪、用哪些模板、产物落哪、这批产物的指纹
#
# 只读查询，doctor 与 render.sh 共用；渲染执行在 render.sh。
# 显式 source import.sh：它定义 import 并建好去重表，否则 `import core/path`
# 会落到 PATH 里的同名程序上（Debian 的 ImageMagick 就有）。

source "${BASH_SOURCE[0]%/*}/../lib/core/import.sh"
import core/path

# 圆角是设计常量：窗口外框交给 picom，只剩输入栏/菜单项这类窗口内部元素要用它，
# 和 picom 的 corner-radius 保持同一个值就统一了。
_RENDER_CORNER_RADIUS="${_RENDER_CORNER_RADIUS:-10}"

# 其余注入值由调用方提供（入口读 `omakase config`，doctor 读配置，测试给固定值）。
_RENDER_FONT_FAMILY="${_RENDER_FONT_FAMILY:-}"
_RENDER_FONT_SIZE="${_RENDER_FONT_SIZE:-}"
_RENDER_FONT_ICON="${_RENDER_FONT_ICON:-}"
_RENDER_CFG_LOADED=0

# 仓库与用户两层：同名主题用户目录整只覆盖仓库那份
OMAKASE_THEMES_DIR="${OMAKASE_THEMES_DIR:-${OMAKASE_HOME:-}/themes}"
THEMES_USER_DIR="${THEMES_USER_DIR:-$(path.config_dir)/themes}"
THEMES_USER_DIR="${THEMES_USER_DIR%/}"
COLORS_DIR="$OMAKASE_THEMES_DIR/colors"
TEMPLATES_DIR="$OMAKASE_THEMES_DIR/templates"
RENDER_CONF_FILE="${RENDER_CONF_FILE:-$OMAKASE_THEMES_DIR/render.conf}"

# 一次解析结果缓存在进程内：render_theme 与 render_reload 各要一遍，
# 而插件那半段要起一次 `omakase plugin paths` 子进程
_RENDER_TARGETS=()
_RENDER_TARGETS_LOADED=0

# 调 omakase 用哪个可执行文件：测试与安装器只有 OMAKASE_HOME，没有 omakase 在 PATH
_themes_omakase() {
  local exe="${OMAKASE:-}"
  [ -n "$exe" ] || exe="${OMAKASE_HOME:-}/bin/omakase"
  [ -x "$exe" ] || exe="omakase"
  printf '%s' "$exe"
}

# 渲染输入 = 配置（算 sed 用）+ 插件渲染声明（render_targets 用）。
# 两者互不依赖：插件清单在后台取，配置在前台取，总耗时≈较慢的那个；
# 插件结果落临时文件（后台任务在子 shell 里，进程内变量传不回来）。
# 函数名沿用 render_config_load：配置是主产物，插件清单是顺带取的。
_RENDER_INPUT_DIR=""
_RENDER_PLUGINS_RC=0

render_config_load() {
  [ "$_RENDER_CFG_LOADED" = 1 ] && return 0
  local dir pid
  dir="$(mktemp -d)" || return 1
  _RENDER_INPUT_DIR="$dir"
  "$(_themes_omakase)" plugin paths --all render.conf > "$dir/plugins" 2> "$dir/plugins.err" &
  pid=$!

  local -a vals=()
  mapfile -t vals < <("$(_themes_omakase)" config ui_font_family ui_font_size nerd_font 2> /dev/null)
  wait "$pid" || _RENDER_PLUGINS_RC=$?

  # 拿不到值就别记成「已加载」，否则后面只会报「字体为空」这种错位的原因
  if [ "${#vals[@]}" -lt 3 ]; then
    _render_inputs_cleanup
    return 1
  fi
  _RENDER_CFG_LOADED=1
  _RENDER_FONT_FAMILY="${vals[0]:-}"
  _RENDER_FONT_SIZE="${vals[1]:-}"
  _RENDER_FONT_ICON="${vals[2]:-}"
}

_render_inputs_cleanup() {
  [ -n "$_RENDER_INPUT_DIR" ] || return 0
  rm -rf "$_RENDER_INPUT_DIR"
  _RENDER_INPUT_DIR=""
}

theme_dir() { # <名字>
  local d
  case "${1:-}" in '' | */* | *..*) return 1 ;; esac
  for d in "$THEMES_USER_DIR/colors/$1" "$COLORS_DIR/$1"; do
    [ -f "$d/colors.toml" ] && {
      printf '%s' "$d"
      return 0
    }
  done
  return 1
}

theme_names() {
  local dir sub name
  for dir in "$COLORS_DIR" "$THEMES_USER_DIR/colors"; do
    [ -d "$dir" ] || continue
    for sub in "$dir"/*/; do
      [ -f "${sub}colors.toml" ] || continue
      name="${sub%/}"
      printf '%s\n' "${name##*/}"
    done
  done | sort -u
}

theme_preview() {
  local dir file
  dir="$(theme_dir "${1:-}")" || return 0
  for file in "$dir/preview.jpg" "$COLORS_DIR/${1:-}/preview.jpg"; do
    [ -f "$file" ] && {
      printf '%s\n' "$file"
      return 0
    }
  done
  return 0
}

# 插件专属模板放在插件目录里，它的 render.conf 写相对插件目录的文件名，由 render_targets 补绝对路径
render_template_path() {
  local tmpl="$1"
  [ -n "$tmpl" ] || return 1
  if [ "${tmpl#/}" != "$tmpl" ] && [ -f "$tmpl" ]; then
    # 插件声明的模板：render_targets 已补成绝对路径（相对名不认，避免命中当前目录的同名文件）
    printf '%s' "$tmpl"
  elif [ -f "$THEMES_USER_DIR/templates/$tmpl" ]; then
    printf '%s' "$THEMES_USER_DIR/templates/$tmpl"
  elif [ -f "$TEMPLATES_DIR/$tmpl" ]; then
    printf '%s' "$TEMPLATES_DIR/$tmpl"
  elif [ -n "${OMAKASE_HOME:-}" ] && [ -f "$OMAKASE_HOME/$tmpl" ]; then
    printf '%s' "$OMAKASE_HOME/$tmpl"
  else
    return 1
  fi
}

render_targets() {
  local app tmpl out reload flags dir conf plugins_out
  local -a parsed=()
  if [ "$_RENDER_TARGETS_LOADED" = 0 ]; then
    [ -f "$RENDER_CONF_FILE" ] || {
      _render_inputs_cleanup
      return 1
    }
    while IFS='|' read -r app tmpl out reload flags; do
      case "$app" in '' | '#'*) continue ;; esac
      parsed+=("$app|$tmpl|$out|$reload|$flags")
    done < "$RENDER_CONF_FILE"

    # 插件自带的产物声明：模板列写相对插件目录的文件名，这里补成绝对路径。
    # 第一方常驻，第三方要已启用，否则拿掉插件后旧产物还会被重建
    if [ -n "$_RENDER_INPUT_DIR" ]; then
      if [ "${_RENDER_PLUGINS_RC:-0}" -ne 0 ]; then
        printf '错误: 取插件渲染清单失败，插件产物不会重建：%s\n' "$(cat "$_RENDER_INPUT_DIR/plugins.err" 2> /dev/null)" >&2
        _render_inputs_cleanup
        return 1
      fi
      plugins_out="$(< "$_RENDER_INPUT_DIR/plugins")"
    elif ! plugins_out="$("$(_themes_omakase)" plugin paths --all render.conf 2>&1)"; then
      printf '错误: 取插件渲染清单失败，插件产物不会重建：%s\n' "$plugins_out" >&2
      return 1
    fi
    while IFS=$'\t' read -r _ conf; do
      [ -n "$conf" ] || continue
      dir="${conf%/*}"
      while IFS='|' read -r app tmpl out reload flags; do
        case "$app" in '' | '#'*) continue ;; esac
        [ -n "$tmpl" ] || continue
        parsed+=("$app|$dir/$tmpl|$out|$reload|$flags")
      done < "$dir/render.conf"
    done <<< "$plugins_out"

    # 全部成功才记缓存：半份结果会让后续调用以为已经算过
    _RENDER_TARGETS=("${parsed[@]}")
    _RENDER_TARGETS_LOADED=1
    # 插件清单已经读进来了，临时目录用完就删（配置值也早已存进变量）
    _render_inputs_cleanup
  fi
  [ "${#_RENDER_TARGETS[@]}" -gt 0 ] || return 0
  printf '%s\n' "${_RENDER_TARGETS[@]}"
}

# 输出路径：`data:` 前缀相对 XDG_DATA_HOME，其余相对 XDG_CONFIG_HOME（沙盒就设这两个）
render_dest() {
  case "$1" in
    data:*) printf '%s/%s' "${XDG_DATA_HOME:-$HOME/.local/share}" "${1#data:}" ;;
    *) printf '%s/%s' "${XDG_CONFIG_HOME:-$HOME/.config}" "$1" ;;
  esac
}

# 渲染签名：版本 + 声明 + 模板与调色板的校验和，用来判断「磁盘上这批产物是不是当前模板渲染的」。
# 给主题名就只算那一份调色板：增删别的主题不该让当前产物过期。
render_signature() { # [主题名]
  [ -n "$_RENDER_FONT_FAMILY" ] || render_config_load || return 1
  local tpl="${TEMPLATES_DIR:-$OMAKASE_THEMES_DIR/templates}"
  local colors="${COLORS_DIR:-$OMAKASE_THEMES_DIR/colors}"
  local had_nullglob=0 theme_dir_used=""
  shopt -q nullglob && had_nullglob=1
  shopt -s nullglob
  # 只扫模板目录的一层子目录（templates/rofi/*.tpl）与插件目录里的模板；更深的层级不计入签名
  local -a tpls=("$tpl"/*.tpl "$tpl"/*/*.tpl) palettes=()
  tpls+=("$THEMES_USER_DIR"/templates/*.tpl "$THEMES_USER_DIR"/templates/*/*.tpl)
  if [ -n "${1:-}" ] && theme_dir_used="$(theme_dir "$1")"; then
    palettes=("$theme_dir_used/colors.toml")
  else
    palettes=("$colors"/*/colors.toml "$THEMES_USER_DIR"/colors/*/colors.toml)
  fi
  if [ -n "${OMAKASE_HOME:-}" ]; then
    tpls+=("$OMAKASE_HOME"/plugins/*/*.tpl "$OMAKASE_HOME"/plugins/*/render.conf)
  fi
  local user_plugins
  user_plugins="$(path.config_dir)/plugins"
  tpls+=("$user_plugins"/*/*.tpl "$user_plugins"/*/render.conf)
  [ "$had_nullglob" = 1 ] || shopt -u nullglob

  # 模板缺失说明安装不完整，交给调用方报错，别在这里产出可疑签名
  [ "${#tpls[@]}" -gt 0 ] || return 1

  {
    cat "$OMAKASE_HOME/VERSION" 2> /dev/null
    cat "$RENDER_CONF_FILE" 2> /dev/null
    # 注入型输入：模板里出现的字体/圆角不来自 colors.toml，改了它们产物就变
    printf '%s\n' "$_RENDER_FONT_FAMILY" "$_RENDER_FONT_SIZE" "$_RENDER_CORNER_RADIUS" "$_RENDER_FONT_ICON"
    # 派生规则在 render.sh、主题枚举在 cli：改哪个都等于改产物
    cat "$OMAKASE_HOME/themes/palette.sh" "$OMAKASE_HOME/themes/render.sh" "$OMAKASE_HOME/themes/cli" 2> /dev/null
    cat "${tpls[@]}"
    cat "${palettes[@]}" 2> /dev/null
  } | cksum | cut -d' ' -f1
}
