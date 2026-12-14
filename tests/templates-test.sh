#!/usr/bin/env bash
# 模板可移植性：不写死别人的机器、全部可渲染

set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

isolate
export OMAKASE_THEMES_DIR="$TEST_BASE/themes"
cp -r "$OMAKASE_HOME/themes" "$OMAKASE_THEMES_DIR"
source "$OMAKASE_HOME/lib/core/import.sh"
source "$OMAKASE_HOME/themes/render.sh"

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

echo "rofi 主题约定"
base_tpl="$(cat "$TEMPLATES_DIR/rofi/base.rasi.tpl")"
has "base 提供 ← 取消" "$base_tpl" 'kb-cancel: "Escape,Control+g,Control+bracketleft,Left"'
has "base 提供 → 接受" "$base_tpl" 'kb-accept-entry: "Control+j,Control+m,Return,KP_Enter,Right"'
total=0 imports=0
for f in "$TEMPLATES_DIR"/rofi/*.rasi.tpl; do
  [ "$(basename "$f")" = base.rasi.tpl ] && continue
  total=$((total + 1))
  grep -q '@import "omakase-base"' "$f" && imports=$((imports + 1))
done
eq "其余 rofi 模板都 @import omakase-base" "$total" "$imports"
for f in "$OMAKASE_HOME"/plugins/*/*.rasi.tpl; do
  [ -f "$f" ] || continue
  has "插件模板 $(basename "$f") 也 @import omakase-base" "$(cat "$f")" '@import "omakase-base"'
done

echo "全部主题 x 全部模板都能渲染"
broken=0
for theme_dir in "$COLORS_DIR"/*/; do
  theme="$(basename "$theme_dir")"
  for tpl in "$TEMPLATES_DIR"/*.tpl "$TEMPLATES_DIR"/*/*.tpl "$OMAKASE_HOME"/plugins/*/*.tpl; do
    [ -f "$tpl" ] || continue
    out="$TEST_BASE/out/$theme-$(printf '%s' "${tpl#$TEMPLATES_DIR/}" | tr '/' '-')"
    if ! render_file "$theme_dir/colors.toml" "$tpl" "$out" > /dev/null 2>&1; then
      bad "渲染失败：$theme / $(basename "$tpl")"
      broken=1
    fi
  done
done
[ "$broken" = 1 ] || ok "10 套主题 x 全部模板渲染通过"

echo "生成的 bspwm 片段是合法 shell 且可独立执行"
render_file "$COLORS_DIR/nord/colors.toml" "$TEMPLATES_DIR/bspwm.sh.tpl" "$TEST_BASE/colors.sh" > /dev/null 2>&1
check "bash -n 通过" bash -n "$TEST_BASE/colors.sh"
has "使用 bspc config" "$(cat "$TEST_BASE/colors.sh")" "bspc config focused_border_color"

echo "字体来自配置，圆角是常量"
mkdir -p "$(dirname "$OMAKASE_CONF_LOCAL_FILE")"
printf 'ui_font_family=TestFont\nui_font_size=14\n' > "$OMAKASE_CONF_LOCAL_FILE"
_RENDER_CFG_LOADED=0
render_file "$COLORS_DIR/nord/colors.toml" "$TEMPLATES_DIR/rofi/base.rasi.tpl" "$TEST_BASE/base.rasi" > /dev/null 2>&1
has "字体由 base 统一提供" "$(cat "$TEST_BASE/base.rasi")" 'font: "TestFont 14"'
render_file "$COLORS_DIR/nord/colors.toml" "$TEMPLATES_DIR/rofi/menu.rasi.tpl" "$TEST_BASE/s.rasi" > /dev/null 2>&1
rasi="$(cat "$TEST_BASE/s.rasi")"
has "圆角用常量而非配置" "$rasi" "border-radius: 10px"
lacks "配置里的 corner_radius 不再生效" "$rasi" "border-radius: 7px"
lacks "模板不再重复写 font（继承 base）" "$rasi" 'font: "'

echo "插件的渲染声明从各自目录合并进来"
targets="$(render_targets)"
has "launcher 声明可用" "$targets" "plugins/launcher/launcher.rasi.tpl"
has "powermenu 声明可用" "$targets" "plugins/powermenu/powermenu.rasi.tpl"
has "calendar 声明可用" "$targets" "plugins/calendar/calendar.rasi.tpl"
lacks "中心声明里不再罗列插件产物" "$(cat "$RENDER_CONF_FILE")" "plugins/launcher/launcher.rasi.tpl"

echo "polybar 模块定义在各插件目录，插件清单统一引用"
first="$(cat "$OMAKASE_HOME/plugins/polybar.ini")"
has "引用第三方生成物" "$first" "omakase/polybar/plugins.ini"
has "清单含启动器" "$first" "plugins/launcher/polybar.ini"
has "清单含电源菜单" "$first" "plugins/powermenu/polybar.ini"
has "清单含日期" "$first" "plugins/calendar/polybar.ini"
pm="$(cat "$OMAKASE_HOME/plugins/powermenu/polybar.ini")"
has "定义 powermenu 模块" "$pm" "[module/powermenu]"
has "点击动作走 plugin run" "$pm" "omakase plugin run powermenu"
date_mod="$(cat "$OMAKASE_HOME/plugins/calendar/polybar.ini")"
has "定义 date 模块" "$date_mod" "[module/date]"
has "颜色用 polybar 变量而非写死" "$date_mod" '${colors.magenta}'

finish
