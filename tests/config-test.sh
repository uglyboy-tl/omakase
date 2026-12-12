#!/usr/bin/env bash
# 配置层：默认值、本地覆盖、路径展开、列表拆分、key 枚举

set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

isolate
source "$OMAKASE_HOME/lib/core/import.sh"
source "$OMAKASE_HOME/lib/config.sh"

echo "默认值"
eq "terminal 默认 ghostty" "ghostty" "$(omakase_conf terminal)"
eq "缺省时用调用方给的默认值" "fallback" "$(omakase_conf no_such_key fallback)"
eq "带默认值的键" "5" "$(omakase_conf volume_step 5)"
echo "插件自带的默认值"
eq "插件 defaults.conf 被合并进来（volume）" "5" "$(omakase_conf volume_step)"
eq "插件 defaults.conf 被合并进来（powermenu）" "lock,logout,back" "$(omakase_conf powermenu_advanced)"
eq "omakase_conf_default 返回声明值" "5" "$(omakase_conf_default volume_step)"
T="$TEST_BASE/trailws"
mkdir -p "$T/omakase/plugins/x"
printf 'id=x\nname=X\nbin=impl\n' > "$T/omakase/plugins/x/plugin.conf"
printf 'trail_key=7   \n' > "$T/omakase/plugins/x/defaults.conf"
eq "默认值去掉行尾空白" "7" "$(OMAKASE_PLUGIN_USER_DIR="$T/omakase/plugins" bash -c 'source "$1/lib/core/import.sh"; import config; omakase_conf_default trail_key' _ "$OMAKASE_HOME" 2> /dev/null)"

echo "本地覆盖"
mkdir -p "$(dirname "$OMAKASE_CONF_LOCAL_FILE")"
# shellcheck disable=SC2088  # 这里就是要测字面量 ~/ 的展开
cat > "$OMAKASE_CONF_LOCAL_FILE" << 'EOF'
# 只覆盖想改的项
volume_step=8
screenshot_dir=~/shots
EOF
# 配置在加载时读取，改完要重新载入
_config_load
eq "覆盖生效" "8" "$(omakase_conf volume_step)"
eq "未覆盖的键保持默认" "ghostty" "$(omakase_conf terminal)"
eq "波浪号展开为 $HOME" "$HOME/shots" "$(omakase_conf screenshot_dir)"

echo "列表与 key"
list="$(omakase_conf_list font_fallback)"
eq "font_fallback 拆成 4 项" "4" "$(printf '%s\n' "$list" | wc -l)"
has "font_fallback 含 Maple" "$list" "Maple Mono Normal CN"
keys="$(omakase_conf_keys)"
has "keys 含 screensaver_idle_seconds" "$keys" "screensaver_idle_seconds"
has "keys 含 x_screensaver" "$keys" "x_screensaver"

echo "列表解析不展开 glob、且去掉两端空白"
printf 'font_fallback=*.conf, Maple*\n' > "$OMAKASE_CONF_LOCAL_FILE"
_config_load
list="$(omakase_conf_list font_fallback)"
has "glob 字符原样保留" "$list" "*.conf"
has "第二项去掉了前导空格" "$list" "Maple*"
lacks "没有展开成文件名" "$list" "colors.toml"
printf 'powermenu_advanced=lock, logout, back\n' > "$OMAKASE_CONF_LOCAL_FILE"
_config_load
eq "空格分隔的三项都认" "3" "$(omakase_conf_list powermenu_advanced | wc -l)"

echo "空值语义"
printf 'wallpaper_dir=\n' > "$OMAKASE_CONF_LOCAL_FILE"
_config_load
eq "空值等于未设置（用默认）" "fallback" "$(omakase_conf wallpaper_dir fallback)"

echo "沙盒覆盖（XDG_CONFIG_HOME 指向临时目录）"
eq "path.config_dir 跟随沙盒" "$TEST_BASE/ovr/omakase" \
  "$(XDG_CONFIG_HOME="$TEST_BASE/ovr" bash -c 'source "$1/lib/core/import.sh"; import core/path; path.config_dir' _ "$OMAKASE_HOME")"
eq "render 目标落在沙盒里" "$TEST_BASE/ovr/rofi/colors.rasi" \
  "$(XDG_CONFIG_HOME="$TEST_BASE/ovr" bash -c 'source "$1/lib/core/import.sh"; import core/path render; render_dest rofi/colors.rasi' _ "$OMAKASE_HOME")"

finish
