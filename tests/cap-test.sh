#!/usr/bin/env bash
# 能力层：后端选择、回落、失败语义（后端命令用 stub，不碰真实桌面）

set -uo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
isolate

STUB="$TEST_BASE/bin"
mkdir -p "$STUB"

stub() {
  cat > "$STUB/$1" << EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$TEST_BASE/calls.log"
exit ${2:-0}
EOF
  chmod +x "$STUB/$1"
}

export WALLPAPER_DIR="$TEST_BASE/walls" # 别回落到仓库里的 vendor/ submodule

source "$OMAKASE_HOME/lib/core/import.sh"
source "$OMAKASE_HOME/lib/config.sh"
source "$OMAKASE_HOME/lib/api/notify.sh"
source "$OMAKASE_HOME/lib/api/clipboard/api.sh"
source "$OMAKASE_HOME/lib/ui-wallpaper.sh"
mkdir -p "$(dirname "$OMAKASE_CONF_LOCAL")"

echo "notify：桌面后端 / 终端回落"
stub notify-send
out="$(DISPLAY=:0 PATH="$STUB:$PATH" notify "正文")"
eq "有会话时走 notify-send" "0" "$?"
has "参数顺序是 -u urgency 标题 正文" "$(cat "$TEST_BASE/calls.log")" "-u normal 设置 正文"
rm -f "$TEST_BASE/calls.log"
out="$(
  unset DISPLAY WAYLAND_DISPLAY
  PATH="$STUB:$PATH" notify "终端正文"
)"
eq "无会话时落 stdout" "终端正文" "$out"
err="$(
  unset DISPLAY WAYLAND_DISPLAY
  PATH="$STUB:$PATH" notify_error "终端错误" 2>&1 > /dev/null
)"
eq "critical 走 stderr" "终端错误" "$err"
stub notify-send 1
out="$(DISPLAY=:0 PATH="$STUB:$PATH" notify "后端失败回落")"
eq "notify-send 失败时回落 stdout" "后端失败回落" "$out"
stub notify-send

CLI="$OMAKASE_HOME/bin/omakase"

# 命令行入口跑子进程：handler 里的 args.process 会 exit，同进程调用会连带结束测试
echo "notify：命令行入口"
out="$(env -u DISPLAY -u WAYLAND_DISPLAY "$CLI" notify "第一行" "第二行")"
eq "多说几句合成一条" "第一行 第二行" "$out"
"$CLI" notify > /dev/null 2>&1
eq "缺文本给用法" "1" "$?"
"$CLI" notify -e > /dev/null 2>&1
eq "-e 缺文本也给用法" "1" "$?"

echo "clipboard：写剪贴板 / 缺后端"
stub xclip
printf 'abc' | PATH="$STUB:$PATH" clipboard_put text/plain ""
eq "有 xclip 时返回 0" "0" "$?"
has "传给 xclip 的 mime 与选择区" "$(cat "$TEST_BASE/calls.log")" "-selection clipboard -t text/plain"
rm -f "$TEST_BASE/calls.log"
printf 'abc' | PATH="$STUB:$PATH" clipboard_put text/plain
has "省略文件参数也能用（截图就是这样调的）" "$(cat "$TEST_BASE/calls.log")" "-selection clipboard -t text/plain"
rm -f "$TEST_BASE/calls.log"
printf 'abc' | PATH=/nonexistent clipboard_put text/plain ""
eq "缺后端返回 1" "1" "$?"
printf 'abc' | PATH="$STUB:$PATH" "$CLI" clipboard > /dev/null 2>&1
eq "不给文件就从 stdin 读" "0" "$?"
"$CLI" clipboard /nonexistent 多余 > /dev/null 2>&1
eq "读不到文件返回 1（多余参数不看）" "1" "$?"
"$CLI" clipboard -t > /dev/null 2>&1
eq "-t 缺值给用法" "1" "$?"

echo "osd：后端清单与分派"
eq "osd 键的取值清单" "dunst notify-send none" "$(osd_backend_names | tr '\n' ' ' | sed 's/ $//')"

# 配置在进程启动时加载一次，所以每个后端用例都开一个新进程
osd_fresh() {
  printf '%s\n' "$1" > "$OMAKASE_CONF_LOCAL"
  PATH="$STUB:$PATH" bash -c '
    source "$OMAKASE_HOME/lib/core/import.sh"
    import config api/notify
    notify_osd "$1" "$2"
  ' _ "$2" "$3" < /dev/null
}

stub dunstify
stub notify-send
osd_fresh 'osd=none' 30 "静音"
lacks "osd=none 时什么也不发" "$(cat "$TEST_BASE/calls.log" 2> /dev/null || true)" "30"

stub pgrep
stub dunstify
osd_fresh 'osd=dunst' 30 "音量"
has "dunst 后端用 dunstify 且原位替换" "$(cat "$TEST_BASE/calls.log")" "-r 2593"
has "带数值参数" "$(cat "$TEST_BASE/calls.log")" "int:value:30"
rm -f "$TEST_BASE/calls.log"

stub notify-send
osd_fresh 'osd=notify-send' 40 "亮度"
has "notify-send 后端带超时" "$(cat "$TEST_BASE/calls.log")" "-t 1500"
rm -f "$TEST_BASE/calls.log" "$OMAKASE_CONF_LOCAL"

echo "wallpaper：内置后端按小时取图"
mkdir -p "$WALLPAPER_DIR/evening"
touch "$WALLPAPER_DIR/evening/$(date +%-H).jpg" "$WALLPAPER_DIR/evening/12.jpg"
stub feh
PATH="$STUB:$PATH" wallpaper_apply evening
eq "套用后写状态" "evening" "$(wallpaper_current)"
has "内置后端用 feh --bg-fill 当前小时的图" "$(cat "$TEST_BASE/calls.log")" \
  "--bg-fill $WALLPAPER_DIR/evening/$(date +%-H).jpg"
eq "预览固定取 12 点那张" "$WALLPAPER_DIR/evening/12.jpg" "$(wallpaper_preview evening)"
has "列表里有已选风格" "$(wallpaper_list)" "evening"
has "@预设展开成完整命令" "$(cat "$TEST_BASE/calls.log" 2> /dev/null || true)" "--bg-fill"
rm -f "$TEST_BASE/calls.log"
WALLPAPER_CMD="@nosuch" PATH="$STUB:$PATH" wallpaper_set_image evening > /dev/null 2>&1
eq "未知预设返回 1" "1" "$?"
WALLPAPER_CMD="feh --bg-fill {img} && printf done >> \"$TEST_BASE/chain.log\"" \
  PATH="$STUB:$PATH" wallpaper_set_image evening
has "命令串里的 && 会串起来执行" "$(cat "$TEST_BASE/chain.log" 2> /dev/null || true)" "done"
rm -f "$TEST_BASE/chain.log"
WALLPAPER_CMD="printf %s" wallpaper_set_image evening > "$TEST_BASE/q.log" 2>&1
has "不写占位符时图片追加到末尾" "$(cat "$TEST_BASE/q.log")" "$WALLPAPER_DIR/evening/$(date +%-H).jpg"
WALLPAPER_CMD="printf %s {img}" wallpaper_set_image evening > "$TEST_BASE/q.log" 2>&1
has "写了占位符就原位代入" "$(cat "$TEST_BASE/q.log")" "$WALLPAPER_DIR/evening/$(date +%-H).jpg"
mkdir -p "$WALLPAPER_DIR/sp ace"
touch "$WALLPAPER_DIR/sp ace/$(date +%-H).jpg"
WALLPAPER_CMD="printf %s \"{img}\"" wallpaper_set_image "sp ace" > "$TEST_BASE/q.log" 2>&1
has "占位符外自己加引号能扛住空格" "$(cat "$TEST_BASE/q.log")" "$WALLPAPER_DIR/sp ace/$(date +%-H).jpg"
stub gsettings
WALLPAPER_CMD="@gnome" PATH="$STUB:$PATH" wallpaper_set_image evening
has "@gnome 预设补上 file:// 前缀" "$(cat "$TEST_BASE/calls.log")" "file://$WALLPAPER_DIR/evening/$(date +%-H).jpg"
has "@gnome 预设同时设锁屏图" "$(cat "$TEST_BASE/calls.log")" "org.gnome.desktop.screensaver"
rm -f "$TEST_BASE/calls.log"
mkdir -p "$WALLPAPER_DIR/a&b"
touch "$WALLPAPER_DIR/a&b/$(date +%-H).jpg"
WALLPAPER_CMD='printf %s "{img}"' wallpaper_set_image "a&b" > "$TEST_BASE/amp.log" 2>&1
has "路径含 & 时不会被当成匹配文本" "$(cat "$TEST_BASE/amp.log")" "$WALLPAPER_DIR/a&b/$(date +%-H).jpg"
WALLPAPER_CMD="false" PATH="$STUB:$PATH" wallpaper_set_image evening > /dev/null 2>&1
eq "后端失败时返回 1" "1" "$?"
PATH="$STUB:$PATH" wallpaper_set_image nosuch > /dev/null 2>&1
eq "风格不存在时返回 1" "1" "$?"
mkdir -p "$WALLPAPER_DIR/nohour"
WALLPAPER_QUIET=1 PATH="$STUB:$PATH" wallpaper_set_image nohour > "$TEST_BASE/nohour.log" 2>&1
eq "缺当前小时的图时返回 1" "1" "$?"
has "缺图提示指名到具体小时" "$(cat "$TEST_BASE/nohour.log")" "点的图"
PATH="$STUB:$PATH" wallpaper_apply nosuch > /dev/null 2>&1
eq "套用不存在的风格返回 1" "1" "$?"
WALLPAPER_STATE_FILE="$TEST_BASE/none" wallpaper_refresh > /dev/null 2>&1
eq "没有记录风格时 refresh 返回 2（区分于失败）" "2" "$?"

echo "wallpaper：refresh 入口与状态区分"
WALLPAPER_STATE_FILE="$TEST_BASE/w/none" _wallpaper_refresh_log > /dev/null 2>&1
eq "没有记录风格时 --refresh 返回 2" "2" "$?"
mkdir -p "$TEST_BASE/w"
printf 'evening\n' > "$TEST_BASE/w/none"
PATH="$STUB:$PATH" _wallpaper_refresh_log > /dev/null 2>&1
eq "有记录风格时 --refresh 返回 0" "0" "$?"

echo "omakase 子命令的参数校验"
"$CLI" notify --osd 150 "超范围" > /dev/null 2>&1
eq "notify --osd 拒绝 0-100 之外" "1" "$?"
"$CLI" notify --osd > /dev/null 2>&1
eq "notify --osd 缺值给用法" "1" "$?"
PATH="$STUB:$PATH" "$CLI" notify --osd 42 "音量" > /dev/null 2>&1
eq "notify --osd 正常发送" "0" "$?"
"$CLI" clipboard /nonexistent-file > /dev/null 2>&1
eq "clipboard 读不到文件返回 1" "1" "$?"

echo "屏保：归在 power 下"
"$CLI" power screensaver --status > /dev/null 2>&1
eq "power screensaver --status 可运行" "0" "$?"
"$CLI" ui-screensaver > /dev/null 2>&1
eq "ui-screensaver 已不存在" "1" "$?"
"$CLI" sys-screensaver > /dev/null 2>&1
eq "sys-screensaver 已不存在" "1" "$?"
"$CLI" sys-screensaver-dbus > /dev/null 2>&1
eq "sys-screensaver-dbus 已不存在" "1" "$?"

echo "子命令表"
"$CLI" --version > /dev/null 2>&1
eq "--version 命中" "0" "$?"
"$CLI" version > /dev/null 2>&1
eq "裸词 version 不再当子命令" "1" "$?"
"$CLI" > /dev/null 2>&1
eq "不带参数打帮助并退出 0" "0" "$?"
"$CLI" nosuchcommand > /dev/null 2>&1
eq "未注册子命令返回 1" "1" "$?"
PATH="$STUB:$PATH" "$CLI" notify --osd 42 文本 多余 > /dev/null 2>&1
eq "notify --osd 多给的位置参数也照常用" "0" "$?"

echo "doctor deps：一行一包 / --missing 是子集 / 退出码只看 core"
all="$("$CLI" doctor deps)"
eq "每个依赖都是三列" "0" "$(printf '%s\n' "$all" | awk -F'\t' 'NF != 3' | wc -l)"
has "含 core 分节且已就位的 bash" "$all" "$(printf 'bash\tcore\tpresent')"
missing="$("$CLI" doctor deps --missing)"
eq "--missing 只给 full 的子集" "" "$(printf '%s\n' "$missing" | grep -Fvxf <(printf '%s\n' "$all"))"
eq "--missing 不再出现 present 行" "0" "$(printf '%s\n' "$missing" | grep -c present)"
core_missing="$(printf '%s\n' "$missing" | awk -F'\t' '$2 == "core"' | wc -l)"
"$CLI" doctor deps --missing > /dev/null 2>&1
rc=$?
eq "core 有缺才退出 1" "$([ "$core_missing" -eq 0 ] && echo 0 || echo 1)" "$rc"
"$CLI" doctor deps watch > /dev/null 2>&1
eq "多余的位置参数给用法" "1" "$?"

finish
