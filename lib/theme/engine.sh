#!/usr/bin/env bash
# theme/engine.sh - 主题调用方逻辑：主题目录、渲染清单/模板、签名、引擎执行
#
# themes/ 只保存主题数据和 Python 渲染引擎；目录发现、模板目标、输出路径、签名、
# 主程序/安装判断和重载都由调用方（ui-theme / doctor）在这里管理。

import core/path layer

path.config_dir _THEME_CONFIG_DIR
path.state_dir _THEME_STATE_DIR

OMAKASE_THEMES_DIR="${OMAKASE_THEMES_DIR:-$OMAKASE_HOME/themes}"
THEMES_USER_DIR="${THEMES_USER_DIR:-$_THEME_CONFIG_DIR/themes}"
THEMES_USER_DIR="${THEMES_USER_DIR%/}"
THEME_STATE_DIR="${THEME_STATE_DIR:-$_THEME_STATE_DIR}"
MENU_RENDER_CONF="${MENU_RENDER_CONF:-$OMAKASE_HOME/menu/render.conf}"
THEME_RENDER_ENGINE="${THEME_RENDER_ENGINE:-$OMAKASE_HOME/themes/render.py}"

# 圆角是设计常量：窗口外框交给 picom，只剩输入栏/菜单项这类窗口内部元素要用它，
# 和 picom 的 corner-radius 保持同一个值就统一了。
_THEME_CORNER_RADIUS=10
_THEME_FONT_FAMILY=""
_THEME_FONT_SIZE=""
_THEME_FONT_ICON=""
_THEME_FONTS_LOADED=0

# 渲染输入里的配置值（字体/尺寸/图标）：调用方负责读取，只在这里汇聚一次
theme_fonts_load() {
  [ "$_THEME_FONTS_LOADED" = 1 ] && return 0
  import config/engine
  omakase_conf_var _THEME_FONT_FAMILY ui_font_family
  omakase_conf_var _THEME_FONT_SIZE ui_font_size
  omakase_conf_var _THEME_FONT_ICON nerd_font
  _THEME_FONTS_LOADED=1
}

theme_dir() { # <名字>：用户层优先，结果写 REPLY
  layer_find "${1:-}" colors.toml "$THEMES_USER_DIR" "$OMAKASE_THEMES_DIR"
}

# 仓库与用户两层合并；同名只列一次（谁的生效由 theme_dir 决定）
theme_list() {
  layer_list colors.toml "$OMAKASE_THEMES_DIR" "$THEMES_USER_DIR"
}

theme_preview() { # <名字>：预览图路径，用户目录没有则回落仓库同名主题；结果写 REPLY
  local file
  REPLY=""
  theme_dir "${1:-}" || return 0
  for file in "$REPLY/preview.jpg" "$OMAKASE_THEMES_DIR/${1:-}/preview.jpg"; do
    [ -f "$file" ] || continue
    REPLY="$file"
    return 0
  done
  REPLY=""
}

# 输出路径：`data:` 前缀相对 XDG_DATA_HOME，其余相对 XDG_CONFIG_HOME；结果写 REPLY
theme_output_path() { # <声明里的输出路径>
  case "$1" in
    data:*) REPLY="${XDG_DATA_HOME:-$HOME/.local/share}/${1#data:}" ;;
    *) REPLY="${XDG_CONFIG_HOME:-$HOME/.config}/$1" ;;
  esac
}

# 解析一份 render.conf：模板路径相对 render.conf 所在目录；结果写入目标数组。
# override 非空时（菜单模板）相对路径先看用户覆盖层。
_theme_parse_render_conf() { # <conf> <base_dir> <override_dir>
  local conf="$1" base="$2" override="$3" app tmpl out reload flags abs
  _THEME_RENDER_CONFS+=("$conf")
  while IFS='|' read -r app tmpl out reload flags || [ -n "$app" ]; do
    case "$app" in '' | '#'*) continue ;; esac
    [ -n "$tmpl" ] && [ -n "$out" ] || continue
    case "$tmpl" in
      /* | .. | ../* | */.. | */../*)
        printf 'render.conf 模板必须是相对路径：%s（%s）\n' "$tmpl" "$conf" >&2
        return 1
        ;;
    esac
    abs="$base/$tmpl"
    if [ -n "$override" ] && [ -f "$override/$tmpl" ]; then
      abs="$override/$tmpl"
    fi
    theme_output_path "$out"
    _THEME_RENDER_TARGETS+=("$app|$abs|$out|$reload|$flags")
    _THEME_TARGET_APPS+=("$app")
    _THEME_TARGET_TEMPLATES+=("$abs")
    _THEME_TARGET_DESTS+=("$REPLY")
    _THEME_TARGET_FLAGS+=("$flags")
    [ -f "$abs" ] && _THEME_TEMPLATES+=("$abs")
  done < "$conf"
}

# 一次收集并解析 menu/render.conf + active 插件 render.conf；模板落成绝对路径
_THEME_RENDER_CONFS=()
_THEME_RENDER_TARGETS=()
_THEME_TEMPLATES=()
_THEME_TARGET_APPS=()
_THEME_TARGET_TEMPLATES=()
_THEME_TARGET_DESTS=()
_THEME_TARGET_FLAGS=()
_THEME_TARGETS_LOADED=0
_theme_load_render_targets() {
  [ "$_THEME_TARGETS_LOADED" = 1 ] && return 0
  _THEME_RENDER_CONFS=()
  _THEME_RENDER_TARGETS=()
  _THEME_TEMPLATES=()
  _THEME_TARGET_APPS=()
  _THEME_TARGET_TEMPLATES=()
  _THEME_TARGET_DESTS=()
  _THEME_TARGET_FLAGS=()
  import plugin/registry
  local dir
  if [ -f "$MENU_RENDER_CONF" ]; then
    _theme_parse_render_conf "$MENU_RENDER_CONF" "${MENU_RENDER_CONF%/*}" "$THEMES_USER_DIR" || return 1
  fi
  plugin_active_dirs > /dev/null || return 1
  for dir in "${PLUGIN_ACTIVE_DIRS[@]}"; do
    [ -f "$dir/render.conf" ] || continue
    _theme_parse_render_conf "$dir/render.conf" "$dir" "" || return 1
  done
  _THEME_TARGETS_LOADED=1
}

theme_render_targets() {
  _theme_load_render_targets || return 1
  [ "${#_THEME_RENDER_TARGETS[@]}" -gt 0 ] || return 0
  printf '%s\n' "${_THEME_RENDER_TARGETS[@]}"
}

# 渲染签名：声明 / 注入值 / 模板 / 调色板 / 引擎代码的校验和，用来判断磁盘产物是否过期。
# 给主题名只算那一份调色板：增删别的主题不该让当前产物过期。
theme_render_signature() { # [主题名]；结果写 REPLY
  REPLY=""
  theme_fonts_load || return 1
  local had_nullglob=0 sum
  local -a palettes=()
  if [ -n "${1:-}" ]; then
    theme_dir "$1" || return 1
    palettes=("$REPLY/colors.toml")
  else
    shopt -q nullglob && had_nullglob=1
    shopt -s nullglob
    palettes=("$OMAKASE_THEMES_DIR"/*/colors.toml "$THEMES_USER_DIR"/*/colors.toml)
    [ "$had_nullglob" = 1 ] || shopt -u nullglob
  fi

  _theme_load_render_targets || return 1
  # 引用的模板缺失说明安装不完整，交给调用方报错，别在这里产出可疑签名
  [ "${#_THEME_TEMPLATES[@]}" -gt 0 ] && [ "${#_THEME_TEMPLATES[@]}" -eq "${#_THEME_RENDER_TARGETS[@]}" ] || return 1

  # 合并成一次 cat + cksum，避免流水线里多起 cat/cut；注入值与代码都算输入
  read -r sum _ < <({
    printf '%s\n' "${_THEME_RENDER_CONFS[@]}" "${_THEME_TEMPLATES[@]}" \
      "$_THEME_FONT_FAMILY" "$_THEME_FONT_SIZE" "$_THEME_CORNER_RADIUS" "$_THEME_FONT_ICON"
    cat "${_THEME_RENDER_CONFS[@]}" "${_THEME_TEMPLATES[@]}" \
      "$OMAKASE_HOME"/lib/theme/engine.sh "$OMAKASE_HOME"/lib/ui-theme.sh \
      "$THEME_RENDER_ENGINE" "${palettes[@]}" 2> /dev/null
  } | cksum)
  [ -n "$sum" ] || return 1
  REPLY="$sum"
}

# 调渲染引擎（单进程）：$1 是 colors.toml，$2 是「模板<TAB>输出」行；注入值走环境变量
_theme_engine() {
  _RENDER_FONT_FAMILY="$_THEME_FONT_FAMILY" \
    _RENDER_FONT_SIZE="$_THEME_FONT_SIZE" \
    _RENDER_FONT_ICON="$_THEME_FONT_ICON" \
    _RENDER_CORNER_RADIUS="$_THEME_CORNER_RADIUS" \
    python3 -S "$THEME_RENDER_ENGINE" "$1" <<< "$2"
}

# 这个目标在当前机器上要不要处理：标记 `always` 或应用已安装
_theme_render_wanted() { # <应用> <标记>
  [[ ",$2," == *",always,"* ]] || command -v "$1" > /dev/null 2>&1
}

# 单个目标渲染（模板矩阵测试用）；生产路径走 theme_render_outputs 一次渲染整批
theme_render_file() { # <colors.toml> <模板> <输出>
  if [ $# -lt 3 ]; then
    echo "用法: theme_render_file <colors.toml> <template.tpl> <output>" >&2
    return 1
  fi
  theme_fonts_load || return 1
  _theme_engine "$1" "$2"$'\t'"$3"
}

# 只处理已安装的应用（除 render.conf 标了 always 的）；整批交给引擎，失败时目标都不动
theme_render_outputs() { # <主题> [已算好的签名]
  local theme="$1" pre_sig="${2:-}" i tmpl colors
  local -a pairs=()

  theme_dir "$theme" || {
    printf '主题不存在：%s\n' "$theme" >&2
    return 1
  }
  colors="$REPLY/colors.toml"
  theme_fonts_load || return 1

  _theme_load_render_targets || return 1
  for i in "${!_THEME_TARGET_APPS[@]}"; do
    _theme_render_wanted "${_THEME_TARGET_APPS[$i]}" "${_THEME_TARGET_FLAGS[$i]}" || continue
    tmpl="${_THEME_TARGET_TEMPLATES[$i]}"
    if [ ! -f "$tmpl" ]; then
      printf '模板不存在：%s\n' "$tmpl" >&2
      return 1
    fi
    pairs+=("$tmpl"$'\t'"${_THEME_TARGET_DESTS[$i]}")
  done
  [ "${#pairs[@]}" -gt 0 ] || return 1

  # 签名只读输入（模板/调色板/代码），与渲染无依赖：调用方没给就先起后台任务并行算，
  # 给了就直接落临时文件（省一次重复 cksum）。直接写状态目录（带 PID 防并发互写）
  local sig_tmp="$THEME_STATE_DIR/render.sig.$$.tmp" sig_pid="" sig_ok=0 pairs_text
  mkdir -p "$THEME_STATE_DIR" || {
    printf '无法创建主题状态目录：%s\n' "$THEME_STATE_DIR" >&2
    return 1
  }
  if [ -n "$pre_sig" ]; then
    printf '%s\n' "$pre_sig" > "$sig_tmp"
  else
    (theme_render_signature "$theme" && printf '%s\n' "$REPLY") > "$sig_tmp" &
    sig_pid=$!
  fi

  printf -v pairs_text '%s\n' "${pairs[@]}"
  if ! _theme_engine "$colors" "$pairs_text"; then
    if [ -n "$sig_pid" ]; then wait "$sig_pid" 2> /dev/null || true; fi
    rm -f "$sig_tmp"
    return 1
  fi

  # 记下这批产物的输入指纹，doctor / 短路判据靠它发现「模板改了却没重渲染」。
  # 预传签名没有子进程；后台 cksum 分支要先 wait 收尾，再检查结果非空
  if { [ -z "$sig_pid" ] || wait "$sig_pid" 2> /dev/null; } && [ -s "$sig_tmp" ] && mv -f "$sig_tmp" "$THEME_STATE_DIR/render.sig"; then
    sig_ok=1
  else
    rm -f "$sig_tmp"
  fi
  [ "$sig_ok" = 1 ] || printf '警告：主题已渲染，但未能记录签名（%s）\n' "$THEME_STATE_DIR/render.sig" >&2
  return 0
}

# 产物已是最新：签名与上次渲染一致，且每个目标文件都在（缺了要能重建）
theme_outputs_current() { # <主题> [已算好的签名]
  local theme="$1" pre_sig="${2:-}" saved sig i failed=0
  [ -f "$THEME_STATE_DIR/render.sig" ] || return 1
  IFS= read -r saved < "$THEME_STATE_DIR/render.sig" || saved=""
  sig="$pre_sig"
  if [ -z "$sig" ]; then
    theme_render_signature "$theme" || return 1
    sig="$REPLY"
  fi
  [ "$saved" = "$sig" ] || return 1
  # 目标清单取不到时不能当成「没有需要检查的目标」——那会让 apply 误判成已是最新
  _theme_load_render_targets || return 1
  [ "${#_THEME_TARGET_DESTS[@]}" -gt 0 ] || return 1
  # 产物都在就不用管应用装没装；只有「该有却没有」时才去问 command -v（每次 fork）
  for i in "${!_THEME_TARGET_DESTS[@]}"; do
    [ -f "${_THEME_TARGET_DESTS[$i]}" ] && continue
    _theme_render_wanted "${_THEME_TARGET_APPS[$i]}" "${_THEME_TARGET_FLAGS[$i]}" || continue
    failed=1
  done
  return "$failed"
}

# 并行执行 reload 协议行（内部：行格式 kind<TAB>ignore<TAB>app<TAB>cmd）
_theme_run_reloads() {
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

# 按 render.conf 对所有已启用目标重跑 reload 命令；失败不影响调用方
theme_reload_targets() {
  theme_render_targets > /dev/null || return 0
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
  [ -z "$reload_lines" ] || _theme_run_reloads <<< "$reload_lines" || true
  return 0
}
