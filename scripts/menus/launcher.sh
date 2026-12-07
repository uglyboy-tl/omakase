#!/usr/bin/env bash
# launcher.sh - 应用启动器（polybar 开始菜单按钮调用）
#
# 只做一件事：把 rofi 的 drun 模式以我们的主题拉起来。真正的搜索/启动都在 rofi 里，
# 这里不重复实现，也不接管使用者的 drun 配置。

set -euo pipefail

if ! command -v rofi >/dev/null 2>&1; then
	printf '需要 rofi（本脚本调 rofi -show drun）\n' >&2
	exit 1
fi

# rofi 会在 XDG 配置目录里找 <名字>.rasi；主题由 `omakase theme` 渲染到那里
exec rofi -no-lazy-grab -show drun -theme omakase-launcher "$@"
