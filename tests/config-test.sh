#!/usr/bin/env bash
# tests/config-test.sh - 配置层：默认值、本地覆盖、路径展开、列表拆分、key 枚举

set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

isolate
source "$OMAKASE_HOME/lib/config.sh"

echo "默认值"
eq "terminal 默认 ghostty" "ghostty" "$(omakase_conf terminal)"
eq "缺省时用调用方给的默认值" "fallback" "$(omakase_conf no_such_key fallback)"
eq "带默认值的键" "5" "$(omakase_conf volume_step 5)"

echo "本地覆盖"
mkdir -p "$(dirname "$OMAKASE_CONF_LOCAL")"
# shellcheck disable=SC2088  # 这里就是要测字面量 ~/ 的展开
cat > "$OMAKASE_CONF_LOCAL" <<'EOF'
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
has "keys 含 dpms_off_minutes" "$keys" "dpms_off_minutes"
has "keys 含 x_screensaver" "$keys" "x_screensaver"

echo "空值语义"
printf 'wallpaper_dir=\n' > "$OMAKASE_CONF_LOCAL"
_config_load
eq "空值等于未设置（用默认）" "fallback" "$(omakase_conf wallpaper_dir fallback)"

finish
