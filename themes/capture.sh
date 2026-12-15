#!/usr/bin/env bash
# 主题预览截图：固定 tmux 布局 -> 切分辨率 -> 在桌面 III 开 ghostty（平铺）-> 截图 -> 清理

set -euo pipefail

OMAKASE_HOME="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"
source "$OMAKASE_HOME/lib/core/import.sh"
import core/path
path.config_dir CAPTURE_CONFIG_DIR
path.state_dir CAPTURE_STATE_DIR
COLORS_DIR="$OMAKASE_HOME/themes/colors"
STATE_FILE="$CAPTURE_STATE_DIR/theme/current"

ALL=0
FORCE=0
ONLY=""
OUT=""

usage() {
  echo "用法: capture.sh <输出图片路径> | --all [--force] [--only <主题1,主题2>]" >&2
  exit 1
}

while [ $# -gt 0 ]; do
  case "$1" in
    --all)
      ALL=1; shift
      ;;
    --force)
      FORCE=1; shift
      ;;
    --only)
      ONLY="${2:?--only 需要主题名，逗号分隔}"
      ALL=1; shift 2
      ;;
    --only=*)
      ONLY="${1#*=}"
      ALL=1; shift
      ;;
    -h | --help) usage ;;
    -*)
      echo "未知参数: $1" >&2
      usage
      ;;
    *)
      OUT="$1"; shift
      ;;
  esac
done
[ "$ALL" = 1 ] || [ -n "$OUT" ] || usage

# 显示器相关：仓库默认 + 用户覆盖，环境变量优先级最高（两个 conf 都是本项目的格式，固定路径）
# shellcheck disable=SC1090
for f in "$OMAKASE_HOME/themes/capture.conf" "$CAPTURE_CONFIG_DIR/capture.conf"; do
  [ -f "$f" ] && . "$f"
done
XOUT="${XOUT:-${capture_output:-}}"
MODE_CAPTURE="${MODE_CAPTURE:-${capture_mode:-2560x1440}}"
RATE_CAPTURE="${RATE_CAPTURE:-${capture_rate:-60}}"
MODE_NATIVE="${MODE_NATIVE:-${capture_mode_native:-2560x1440}}"
RATE_NATIVE="${RATE_NATIVE:-${capture_rate_native:-60}}"
DESKTOP="${DESKTOP:-${capture_desktop:-I}}"

if [ -z "$XOUT" ]; then
  echo "需要先配置 capture_output（xrandr 输出名，例如 DP-0）：写进 ~/.config/omakase/capture.conf" >&2
  exit 1
fi
SESSION="theme-shot"
GHOSTTY_CLASS="com.mitchellh.ghostty"

# 每个 pane 的命令：按自己机器上的路径改；截图里报 command not found 时先看这里
CMD_TL='fastfetch'
CMD_TR='cd "$HOME/Code/BashDev/bashlet/examples" && vim args.sh'
CMD_BR='neomutt'
CMD_BL='cd "$HOME/Code/InkWeave" && yazi'

prev_desktop=""
prev_theme=""
win=""
tmp=""

# 记录下来的布局（字符网格 308x64；pane id 占位符后填）
# 结构: [左上 TL, 左下 BL]  |  [右上 TR, 右下 BR]
layout_body() {
  printf '308x64,0,0{163x64,0,0[163x40,0,0,%s,163x23,0,41,%s],144x64,164,0[144x32,164,0,%s,144x31,164,33,%s]}' \
    "$1" "$2" "$3" "$4"
}

# tmux layout 校验和: 循环右移一位后累加
layout_checksum() {
  LAYOUT="$1" python3 -c 'import os
c=0
for ch in os.environ["LAYOUT"].encode():
    c=((c>>1)|((c&1)<<15))&0xffff
    c=(c+ch)&0xffff
print("%04x"%c)'
}

# ghostty 窗口 id 列表（清残留 / 截图前找窗口）
_ghostty_windows() {
  local id cls
  for id in $(bspc query -N -d "$DESKTOP" 2> /dev/null || true); do
    cls="$(bspc query -T -n "$id" | jq -r '.client.className // empty')"
    [ "$cls" = "$GHOSTTY_CLASS" ] && printf '%s\n' "$id"
  done
}

close_stale_ghostty() {
  local id pid
  while IFS= read -r id; do
    [ -n "$id" ] || continue
    pid="$(bspc query -T -n "$id" | jq -r '.client.pid // empty')"
    [ -n "$pid" ] && kill "$pid" 2> /dev/null || true
  done < <(_ghostty_windows)
}

# 分辨率恢复后 bspwm 不一定跟着重排：曾出现「屏幕已是 3440、窗口还是 2560 宽」，
# 右边空一条；且 `bspc wm -r`、重设 window_gap 都不触发重排，只能重启那些窗口。
_check_tiling() {
  sleep 1 # 给 bspwm 反应 RandR 事件的时间
  bspc wm -d 2> /dev/null | jq -r '
    .monitors[] as $m
    | $m.desktops[]
    | select(.root.rectangle != null)
    | select(($m.rectangle.width  - (.root.rectangle.x + .root.rectangle.width))  > 100
          or ($m.rectangle.height - (.root.rectangle.y + .root.rectangle.height)) > 100)
    | "警告: 桌面 \(.name) 的窗口没铺满监视器（右边缘 \(.root.rectangle.x + .root.rectangle.width) / 屏幕 \($m.rectangle.width)）"
      + "—— bspwm 没有在分辨率恢复后重排，需手动重启受影响的窗口"
  ' 2> /dev/null || true
}

teardown() {
  [ -n "$tmp" ] && rm -f "$tmp"
  xrandr --output "$XOUT" --mode "$MODE_NATIVE" --rate "$RATE_NATIVE" > /dev/null 2>&1 || true
  _check_tiling
  [ -n "$prev_desktop" ] && bspc desktop -f "$prev_desktop" > /dev/null 2>&1 || true
}
trap teardown EXIT

_screen_size() {
  xrandr --query | sed -n 's/.*current \([0-9]*\) x \([0-9]*\).*/\1x\2/p' | head -1
}

# 切到截图分辨率。注意 bspwmrc 里写死了原生分辨率，而换主题会触发 `bspc wm -r`
# -> bspwmrc 重跑 -> 分辨率被改回去，所以每轮套用主题后都要再按一次。
set_capture_mode() { xrandr --output "$XOUT" --mode "$MODE_CAPTURE" --rate "$RATE_CAPTURE"; }

# 分辨率不对时截出来就是原生尺寸（1280x536 而不是 1280x720），静默出错很难发现
_warn_if_wrong_size() {
  local cur
  cur="$(_screen_size)"
  [ "$cur" = "$MODE_CAPTURE" ] || echo "警告: 屏幕当前是 $cur，不是 $MODE_CAPTURE，截图尺寸会不对" >&2
}

# 截图前确认分辨率。换主题会触发 `bspc wm -r`，而 bspwmrc 是**异步**跑的、会把分辨率改回原生，
# 没有可靠的「它跑完了」信号——所以不先固定等两秒，而是到该截图时再按回来
# （改了模式会触发重排重绘，交给下一句 _wait_stable_panes 等稳定）。
_ensure_capture_mode() {
  local i
  for ((i = 0; i < 20; i++)); do
    [ "$(_screen_size)" = "$MODE_CAPTURE" ] && return 0
    set_capture_mode
    sleep 0.2
  done
  return 0
}

start_tmux() {
  tmux kill-session -t "$SESSION" 2> /dev/null || true
  tmux new-session -d -s "$SESSION" -n shot -x 308 -y 64
  local w="$SESSION:shot" ids body
  tmux split-window -h -t "$w"
  tmux split-window -v -t "$w"
  tmux split-window -v -t "$w"

  # select-layout 按 pane index 顺序套用到布局叶子顺序，id 仅作校验
  mapfile -t ids < <(tmux list-panes -t "$w" -F '#{pane_id}' | tr -d '%')
  body="$(layout_body "${ids[0]}" "${ids[1]}" "${ids[2]}" "${ids[3]}")"
  tmux select-layout -t "$w" "$(layout_checksum "$body"),$body"

  tmux send-keys -t "%${ids[0]}" "$CMD_TL" Enter
  tmux send-keys -t "%${ids[1]}" "$CMD_BL" Enter
  tmux send-keys -t "%${ids[2]}" "$CMD_TR" Enter
  tmux send-keys -t "%${ids[3]}" "$CMD_BR" Enter
  tmux select-pane -t "%${ids[0]}"
}

_wait_stable_panes() {
  local w="$SESSION:shot" prev="" text sum p i
  sleep 0.5 # 给 attach 后的首次重绘留时间
  for ((i = 0; i < 60; i++)); do
    text=""
    for p in $(tmux list-panes -t "$w" -F '#{pane_id}' 2> /dev/null); do
      text+="$(tmux capture-pane -p -t "$p" 2> /dev/null)"$'\n'
    done
    # 全空白 = TUI 还没画，继续等（否则会把空 pane 当成“稳定”）
    if [ -n "${text//[[:space:]]/}" ]; then
      sum="$(printf '%s' "$text" | md5sum)"
      [ "$sum" = "$prev" ] && return 0
      prev="$sum"
    fi
    sleep 0.25
  done
  echo "警告: pane 内容 15 秒内没稳定，照常截图" >&2
}

shoot() {
  local out="$1" i
  ghostty -e tmux attach -t "$SESSION" > /dev/null 2>&1 &

  win=""
  for ((i = 0; i < 40; i++)); do
    win="$(_ghostty_windows | head -1)"
    [ -n "$win" ] && break
    sleep 0.25
  done
  if [ -n "$win" ]; then
    bspc node "$win" -t tiled 2> /dev/null || true
  else
    echo "警告: 10 秒内没等到 ghostty 窗口，截图里可能没有终端" >&2
  fi

  _ensure_capture_mode
  _wait_stable_panes
  _warn_if_wrong_size
  # 直接管道进 magick：少一个 2560x1440 的临时 PNG（写盘 + 再读回）
  maim -u | magick - -resize "1280x1280>" -strip -quality 85 "$out"
  echo "已保存: $out ($(du -h "$out" | cut -f1))"
}

stop_tmux() {
  tmux kill-session -t "$SESSION" 2> /dev/null || true
  [ -n "$win" ] && bspc node "$win" -c 2> /dev/null || true
  win=""
}

prev_desktop="$(bspc query -D -d focused --names 2> /dev/null || true)"

# 先定好要处理哪些主题，参数写错就不必动分辨率和桌面了
themes=()
if [ "$ALL" = 1 ]; then
  prev_theme="$(cat "$STATE_FILE" 2> /dev/null || true)"
  [ -d "$COLORS_DIR" ] || {
    echo "错误: 找不到 $COLORS_DIR" >&2; exit 1
  }
  mapfile -t themes < <(
    for d in "$COLORS_DIR"/*/; do
      [ -f "$d/colors.toml" ] || continue
      name="$(basename "$d")"
      if [ -n "$ONLY" ] && [[ ",$ONLY," != *",$name,"* ]]; then continue; fi
      printf '%s\n' "$name"
    done
  )
  [ "${#themes[@]}" -gt 0 ] || {
    echo "没有匹配的主题（--only $ONLY）" >&2; exit 1
  }
fi

close_stale_ghostty
set_capture_mode
bspc desktop -f "$DESKTOP"
# 等桌面真切过去：ghostty 会开在当前聚焦的桌面上，没切完就开出去就截不到
for ((i = 0; i < 20; i++)); do
  [ "$(bspc query -D -d focused --names 2> /dev/null)" = "$DESKTOP" ] && break
  sleep 0.1
done

if [ "$ALL" = 0 ]; then
  start_tmux
  shoot "$OUT"
  stop_tmux
  exit 0
fi

# 套用主题时不弹桌面通知（notify 按 SELECTOR_UI 分派，tui 走 stdout 被吃掉）
apply_theme_quiet() {
  SELECTOR_UI=tui "$OMAKASE_HOME/bin/omakase" ui-theme "$1" > /dev/null
}

i=0
shot=0
last_applied=""
for name in "${themes[@]}"; do
  i=$((i + 1))
  out="$COLORS_DIR/$name/preview.jpg"
  if [ -f "$out" ] && [ "$FORCE" = 0 ]; then
    echo "[$i/${#themes[@]}] $name: 已有 preview.jpg，跳过（--force 可重截）"
    continue
  fi

  echo "[$i/${#themes[@]}] $name: 套用主题..."
  apply_theme_quiet "$name"
  last_applied="$name"
  # 换主题触发 bspc wm -r，而 bspwmrc 是异步跑的、会把分辨率改回原生。
  # 这里只等一个短的窗口让它的 xrandr 落地，然后确定模式：**必须在 start_tmux 前**，
  # 否则 pane 里的命令（fastfetch 会打印 Display 那行）是在原生分辨率下启动的。
  # 截图前还会再确认一次，所以这里差一点也不会截错尺寸。
  sleep 0.5
  _ensure_capture_mode

  start_tmux
  shoot "$out"
  stop_tmux
  shot=$((shot + 1))
done

# 收尾恢复原主题（没截过图就不用恢复；最后套用的就是原主题时也不必再来一遍）
if [ "$shot" -gt 0 ] && [ -n "$prev_theme" ] && [ "$prev_theme" != "$last_applied" ] &&
  [ -f "$COLORS_DIR/$prev_theme/colors.toml" ]; then
  echo "恢复主题: $prev_theme"
  apply_theme_quiet "$prev_theme"
fi

echo "完成: 新截图 $shot 张，共处理 $i 个主题"

# 收尾校验：跑完批量，渲染产物应该就是 theme/current 那套色。
# 曾观察到一次「状态文件已恢复、产物还停在上一个主题」的静默不一致（复现不出来）。
_self_check() {
  local theme want have
  theme="$(cat "$STATE_FILE" 2> /dev/null || true)"
  [ -n "$theme" ] && [ -f "$COLORS_DIR/$theme/colors.toml" ] || return 0
  [ -f "$XDG_CONFIG_HOME/alacritty/colors.toml" ] || return 0
  want="$(sed -n 's/^background *= *"\([^"]*\)".*/\1/p' "$COLORS_DIR/$theme/colors.toml" | head -1)"
  have="$(sed -n 's/^background *= *"\([^"]*\)".*/\1/p' "$XDG_CONFIG_HOME/alacritty/colors.toml" | head -1)"
  if [ -n "$want" ] && [ -n "$have" ] && [ "$want" != "$have" ]; then
    echo "警告: theme/current=$theme (background $want) 但渲染产物是 $have——恢复没生效" >&2
  fi
}
_self_check
