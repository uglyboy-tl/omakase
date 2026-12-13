#!/usr/bin/env bash
# 用户主题：两层合并、同名覆盖、用户模板优先、签名跟着变

set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

isolate

export OMAKASE_THEMES_DIR="$TEST_BASE/themes"
export THEMES_USER_DIR="$TEST_BASE/user-themes"
export RENDER_CONF_FILE="$TEST_BASE/themes/render.conf"
export THEME_STATE_FILE="$TEST_BASE/theme.current"
cp -r "$OMAKASE_HOME/themes" "$OMAKASE_THEMES_DIR"
mkdir -p "$THEMES_USER_DIR/colors" "$THEMES_USER_DIR/templates"

# 新主题：抄一份仓库主题再改一个色
mkdir -p "$THEMES_USER_DIR/colors/mine"
cp "$OMAKASE_THEMES_DIR/colors/nord/colors.toml" "$THEMES_USER_DIR/colors/mine/colors.toml"
# 同名：覆盖仓库的 nord
mkdir -p "$THEMES_USER_DIR/colors/nord"
sed 's/#2e3440/#101010/' "$OMAKASE_THEMES_DIR/colors/nord/colors.toml" > "$THEMES_USER_DIR/colors/nord/colors.toml"

source "$OMAKASE_HOME/lib/core/import.sh"
source "$OMAKASE_HOME/lib/ui-theme.sh"
# ui-theme 的渲染引擎按需加载，这里直接调 theme_dir 需要显式带进来
import render

echo "发现：两层合并"
names="$(theme_names)"
has "用户新主题在列表里" "$names" "mine"
eq "同名主题只出现一次" "1" "$(printf '%s\n' "$names" | grep -cx nord)"
eq "仓库主题仍在" "1" "$(printf '%s\n' "$names" | grep -cx gruvbox)"

echo "解析顺序：用户优先"
eq "同名覆盖" "$THEMES_USER_DIR/colors/nord" "$(theme_dir nord)"
eq "只在仓库里的" "$OMAKASE_THEMES_DIR/colors/gruvbox" "$(theme_dir gruvbox)"
eq "只在用户目录的" "$THEMES_USER_DIR/colors/mine" "$(theme_dir mine)"
if theme_dir "../etc" > /dev/null 2>&1; then bad "带 .. 的名字应拒绝"; else ok "带 .. 的名字被拒"; fi
if theme_validate nosuch; then bad "不存在的主题不该通过校验"; else ok "不存在的主题校验失败"; fi

echo "预览图跟着目录走"
printf 'not-a-real-jpg' > "$THEMES_USER_DIR/colors/mine/preview.jpg"
eq "取用户目录的预览图" "$THEMES_USER_DIR/colors/mine/preview.jpg" "$(theme_preview mine)"
eq "覆盖时回落到仓库同名主题的预览" "$OMAKASE_THEMES_DIR/colors/nord/preview.jpg" "$(theme_preview nord)"
eq "不存在的主题没有预览" "" "$(theme_preview nosuch)"

echo "用户模板优先"
mkdir -p "$THEMES_USER_DIR/templates/rofi"
printf 'user-template {{ background }}\n' > "$THEMES_USER_DIR/templates/rofi/colors.rasi.tpl"
eq "同名模板取用户的" "$THEMES_USER_DIR/templates/rofi/colors.rasi.tpl" "$(render_template_path rofi/colors.rasi.tpl)"
eq "没覆盖的模板仍取仓库的" "$OMAKASE_THEMES_DIR/templates/rofi/viewer.rasi.tpl" \
  "$(render_template_path rofi/viewer.rasi.tpl)"

echo "渲染用用户主题的色值"
out="$TEST_BASE/out.txt"
import render
render "$(theme_dir nord)/colors.toml" "$THEMES_USER_DIR/templates/rofi/colors.rasi.tpl" "$out" > /dev/null 2>&1 ||
  bad "渲染失败"
has "渲染产物来自用户模板" "$(cat "$out" 2> /dev/null)" "user-template"
has "色值取自被覆盖的用户调色板" "$(cat "$out" 2> /dev/null)" "#101010"

echo "缺键的调色板渲染时必须失败"
mkdir -p "$TEST_BASE/broken"
grep -v '^cyan' "$OMAKASE_THEMES_DIR/colors/nord/colors.toml" > "$TEST_BASE/broken/colors.toml"
if render "$TEST_BASE/broken/colors.toml" "$OMAKASE_THEMES_DIR/templates/rofi/colors.rasi.tpl" "$TEST_BASE/broken.out" > /dev/null 2>&1; then
  bad "缺键时应渲染失败"
else
  ok "缺键时渲染失败"
fi
check "失败时不留下产物" test ! -f "$TEST_BASE/broken.out"

echo "doctor 的主题段"
import doctor
mkdir -p "$THEMES_USER_DIR/colors/broken"
# 同时删掉 cyan（模板要用）与 mode（只有调色板自己用）：前者必须报，后者不该报
grep -vE '^(cyan|mode)' "$OMAKASE_THEMES_DIR/colors/nord/colors.toml" > "$THEMES_USER_DIR/colors/broken/colors.toml"
dout="$(doctor_themes 2>&1)"
has "计数含同名覆盖" "$dout" "同名覆盖 1"
has "缺键要点名" "$dout" "用户主题 broken 缺键：cyan"
lacks "只给调色板自己用的 mode 不算缺键" "$dout" "缺键：mode"
has "用户主题有标记" "$dout" "用户（无 preview.jpg）"
rm -rf "$THEMES_USER_DIR/colors/broken"

echo "签名把用户主题与模板算进去"
# 配置在 import 时就缓存了，签名得在新进程里算才是「改完配置再算」
sig() { bash -c 'source "$1/lib/core/import.sh"; import render; render_signature "${2:-}"' _ "$OMAKASE_HOME" "${1:-}"; }
sig_before="$(sig)"
printf '\n# tweak\n' >> "$THEMES_USER_DIR/colors/mine/colors.toml"
[ "$sig_before" != "$(sig)" ] && ok "改用户主题后签名变化" || bad "改用户主题后签名没变"
sig_before="$(sig)"
printf 'v2\n' > "$THEMES_USER_DIR/templates/rofi/colors.rasi.tpl"
[ "$sig_before" != "$(sig)" ] && ok "改用户模板后签名变化" || bad "改用户模板后签名没变"
sig_before="$(sig)"
mkdir -p "$(dirname "$OMAKASE_CONF_LOCAL_FILE")"
printf 'font_size=13\n' >> "$OMAKASE_CONF_LOCAL_FILE"
[ "$sig_before" != "$(sig)" ] && ok "改字体后签名变化" || bad "改字体后签名没变"
sig_before="$(sig)"
printf 'wallpaper_dir=/tmp\n' >> "$OMAKASE_CONF_LOCAL_FILE"
[ "$sig_before" = "$(sig)" ] && ok "改与渲染无关的键签名不变" || bad "无关键不该影响签名"

echo "签名可以只算一个主题"
sig_nord="$(sig nord)"
printf '\n# touch\n' >> "$THEMES_USER_DIR/colors/mine/colors.toml"
[ "$sig_nord" = "$(sig nord)" ] && ok "改别的主题不影响当前主题的签名" || bad "别的主题不该影响"
sig_nord="$(sig nord)"
printf '\n# touch\n' >> "$THEMES_USER_DIR/colors/nord/colors.toml"
[ "$sig_nord" != "$(sig nord)" ] && ok "改该主题本身签名变化" || bad "该主题自身的改动没算进去"

finish
