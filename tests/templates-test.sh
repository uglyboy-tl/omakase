#!/usr/bin/env bash
# tests/templates-test.sh - 模板可移植性：不写死别人的机器、全部可渲染

set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

isolate
export OMAKASE_THEMES_DIR="$TEST_BASE/themes"
cp -r "$OMAKASE_HOME/share/themes" "$OMAKASE_THEMES_DIR"
source "$OMAKASE_HOME/lib/render.sh"

echo "模板不写死本机内容"
bspwm_tpl="$(cat "$TEMPLATES_DIR/bspwm.sh.tpl")"
lacks "bspwm 模板不依赖调用方的 _c 函数" "$bspwm_tpl" "_c "
has "bspwm 模板直接用 bspc config" "$bspwm_tpl" "bspc config normal_border_color"

# btop 的配置文件归用户（它退出时会回写整份配置，抹掉我们的生成标记），
# 所以这里只渲染主题文件，不再整文件接管 btop.conf。
if [ -f "$TEMPLATES_DIR/btop.conf.tpl" ]; then
  bad "不应存在 btop.conf 整文件模板"
else
  ok "不再整文件接管 btop.conf"
fi
check "btop 主题模板存在" test -f "$TEMPLATES_DIR/btop.theme.tpl"

echo "全部主题 x 全部模板都能渲染"
broken=0
for theme_dir in "$COLORS_DIR"/*/; do
  theme="$(basename "$theme_dir")"
  for tpl in "$TEMPLATES_DIR"/*.tpl "$TEMPLATES_DIR"/*/*.tpl; do
    [ -f "$tpl" ] || continue
    out="$TEST_BASE/out/$theme-$(printf '%s' "${tpl#$TEMPLATES_DIR/}" | tr '/' '-')"
    if ! render "$theme_dir/colors.toml" "$tpl" "$out" >/dev/null 2>&1; then
      bad "渲染失败：$theme / $(basename "$tpl")"
      broken=1
    fi
  done
done
[ "$broken" = 1 ] || ok "10 套主题 x 全部模板渲染通过"

echo "生成的 bspwm 片段是合法 shell 且可独立执行"
render "$COLORS_DIR/nord/colors.toml" "$TEMPLATES_DIR/bspwm.sh.tpl" "$TEST_BASE/colors.sh" >/dev/null 2>&1
check "bash -n 通过" bash -n "$TEST_BASE/colors.sh"
has "使用 bspc config" "$(cat "$TEST_BASE/colors.sh")" "bspc config focused_border_color"

echo "字体与圆角来自配置"
mkdir -p "$(dirname "$OMAKASE_CONF_LOCAL")"
printf 'font_family=TestFont\nfont_size=14\ncorner_radius=7\n' > "$OMAKASE_CONF_LOCAL"
_config_load
render "$COLORS_DIR/nord/colors.toml" "$TEMPLATES_DIR/rofi/settings.rasi.tpl" "$TEST_BASE/s.rasi" >/dev/null 2>&1
rasi="$(cat "$TEST_BASE/s.rasi")"
has "字体按配置渲染" "$rasi" "font: \"TestFont 12\""
has "圆角按配置渲染" "$rasi" "border-radius: 7px"

echo "polybar 的三个模块是静态定义（使用者 include-file 直接引用）"
mods="$(cat "$OMAKASE_HOME/share/polybar/modules.ini")"
has "定义 launcher" "$mods" "[module/launcher]"
has "定义 powermenu" "$mods" "[module/powermenu]"
has "定义 date" "$mods" "[module/date]"
has "点击动作走 omakase popup" "$mods" "omakase popup powermenu"
has "颜色用 polybar 变量而非写死" "$mods" '${colors.magenta}'

finish
