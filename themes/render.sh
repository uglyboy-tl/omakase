#!/usr/bin/env bash
# render.sh - 渲染执行：调色板 + 模板 → 目标文件
#
# 声明与路径查询在 palette.sh；这里挑「渲染哪些目标」并把整批交给引擎
# （lib/python/render_theme.py，单进程完成替换/校验/备份/原子替换）。

source "${BASH_SOURCE[0]%/*}/palette.sh"

_RENDER_ENGINE="${BASH_SOURCE[0]%/*}/../lib/python/render_theme.py"

# 调渲染引擎（单进程）：$1 是 colors.toml，$2 是「模板<TAB>输出」行；注入值走环境变量
_render_engine() {
  _RENDER_FONT_FAMILY="$_RENDER_FONT_FAMILY" \
    _RENDER_FONT_SIZE="$_RENDER_FONT_SIZE" \
    _RENDER_FONT_ICON="$_RENDER_FONT_ICON" \
    _RENDER_CORNER_RADIUS="$_RENDER_CORNER_RADIUS" \
    python3 "$_RENDER_ENGINE" "$1" <<< "$2"
}

# 这个目标在当前机器上要不要处理：标记 `always` 或应用已安装
_render_wanted() { # <应用> <标记>
  [[ ",$2," == *",always,"* ]] || command -v "$1" > /dev/null 2>&1
}

# 单个目标渲染（模板矩阵测试用）；生产路径走 render_theme 一次渲染整批
render_file() { # <colors.toml> <模板> <输出>
  if [ $# -lt 3 ]; then
    echo "用法: render_file <colors.toml> <template.tpl> <output>" >&2
    return 1
  fi
  render_fonts_load
  _render_engine "$1" "$2"$'\t'"$3"
}

# 只处理已安装的应用（除 render.conf 标了 always 的）；整批交给引擎，失败时目标都不动
render_theme() { # <主题> [已算好的签名]
  local theme="$1" pre_sig="${2:-}" line app tmpl out reload flags dest colors
  local -a pairs=()

  theme_dir "$theme" || {
    printf '主题不存在：%s\n' "$theme" >&2
    return 1
  }
  colors="$REPLY/colors.toml"
  render_fonts_load

  render_targets > /dev/null || return 1
  for line in "${_RENDER_TARGETS[@]}"; do
    IFS='|' read -r app tmpl out reload flags <<< "$line"
    _render_wanted "$app" "$flags" || continue
    render_dest "$out"
    dest="$REPLY"
    if ! render_template_path "$tmpl"; then
      printf '模板不存在：%s\n' "$tmpl" >&2
      return 1
    fi
    pairs+=("$REPLY"$'\t'"$dest")
  done
  [ "${#pairs[@]}" -gt 0 ] || return 1

  # 签名只读输入（模板/调色板/代码），与渲染无依赖：调用方没给就先起后台任务并行算，
  # 给了就直接落临时文件（省一次重复 cksum）。直接写状态目录（带 PID 防并发互写）
  local sig_tmp="$STATE_DIR/render.sig.$$.tmp" sig_pid="" sig_ready=0 pairs_text
  if [ -d "$STATE_DIR" ] || mkdir -p "$STATE_DIR" 2> /dev/null; then
    sig_ready=1
    if [ -n "$pre_sig" ]; then
      printf '%s\n' "$pre_sig" > "$sig_tmp"
    else
      (render_signature "$theme" > "$sig_tmp") &
      sig_pid=$!
    fi
  fi

  printf -v pairs_text '%s\n' "${pairs[@]}"
  if ! _render_engine "$colors" "$pairs_text"; then
    if [ -n "$sig_pid" ]; then wait "$sig_pid" 2> /dev/null || true; fi
    [ "$sig_ready" = 0 ] || rm -f "$sig_tmp"
    return 1
  fi

  # 记下这批产物的输入指纹，doctor / 短路判据靠它发现「模板改了却没重渲染」。
  # 预传签名没有子进程；后台 cksum 分支要先 wait 收尾，再检查结果非空
  if [ "$sig_ready" = 1 ]; then
    if { [ -z "$sig_pid" ] || wait "$sig_pid" 2> /dev/null; } && [ -s "$sig_tmp" ]; then
      mv -f "$sig_tmp" "$STATE_DIR/render.sig"
    else
      rm -f "$sig_tmp"
    fi
  fi
  return 0
}

# 产物已是最新：签名与上次渲染一致，且每个目标文件都在（缺了要能重建）
render_outputs_current() { # <主题> [已算好的签名]
  local theme="$1" pre_sig="${2:-}" saved sig line app tmpl out reload flags failed=0
  [ -f "$STATE_DIR/render.sig" ] || return 1
  IFS= read -r saved < "$STATE_DIR/render.sig" || saved=""
  sig="$pre_sig"
  [ -n "$sig" ] || sig="$(render_signature "$theme")"
  [ "$saved" = "$sig" ] || return 1
  # 目标清单取不到时不能当成「没有需要检查的目标」——那会让 apply 误判成已是最新
  render_targets > /dev/null || return 1
  [ "${#_RENDER_TARGETS[@]}" -gt 0 ] || return 1
  # 产物都在就不用管应用装没装；只有「该有却没有」时才去问 command -v（每次 fork）
  for line in "${_RENDER_TARGETS[@]}"; do
    IFS='|' read -r app tmpl out reload flags <<< "$line"
    render_dest "$out"
    [ -f "$REPLY" ] && continue
    _render_wanted "$app" "$flags" || continue
    failed=1
  done
  return "$failed"
}

render_reload() {
  local line app tmpl out reload flags failed=0
  [ "${OMAKASE_DRY_RUN:-0}" = 1 ] && return 0
  render_targets > /dev/null || return 0
  for line in "${_RENDER_TARGETS[@]}"; do
    IFS='|' read -r app tmpl out reload flags <<< "$line"
    [ -n "$reload" ] || continue
    command -v "${reload%% *}" > /dev/null 2>&1 || continue
    if ! sh -c "$reload" > /dev/null 2>&1; then
      case "$reload" in
        pkill* | fcitx5-remote*) ;; # 进程没在跑时这些返回非 0，不算失败
        *)
          printf '重载失败: %s（%s）\n' "$app" "$reload" >&2
          failed=1
          ;;
      esac
    fi
  done
  return "$failed"
}
