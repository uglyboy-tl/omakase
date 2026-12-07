#!/usr/bin/env bash
# powermenu.sh - 电源菜单（关机 / 重启 / 高级 → 锁定 / 注销 / 重启到 Windows / BIOS）
#
# 走 systemd + polkit，不用 sudo：本项目所有动作都在使用者权限内完成。
# 「锁定」= 拉起本项目自己的屏保（遮屏，不含认证，有输入即退出）。
# 「重启到 Windows / BIOS」只在使用者自己有 reboot2win / reboot2bios 时出现。
#
# 用法: powermenu.sh [-a] [-c]
#   -a  直接打开高级菜单
#   -c  关机/重启/注销前再确认一次
#
# 高级菜单的内容由配置项 powermenu_advanced 决定（见 share/defaults/default.conf），
# 所以不需要的动作直接从那行里删掉即可。

set -euo pipefail

source "${OMAKASE_HOME:-$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../..}/lib/bootstrap.sh"

I_POWER="󰐥"
I_REBOOT="󰑐"
I_MORE="󰐦"
I_LOCK="󰌾"
I_LOGOUT="󰍃"
I_SUSPEND="󰒲"
I_WIN=""
I_BIOS="󰋊"
I_BACK=""

CONFIRM=0
ADVANCED=0
for arg in "$@"; do
	case "$arg" in
		-a) ADVANCED=1 ;;
		-c) CONFIRM=1 ;;
		-h | --help)
			printf '用法: %s [-a] [-c]\n' "$(basename "$0")"
			exit 0
			;;
		*)
			printf '未知参数: %s\n' "$arg" >&2
			exit 1
			;;
	esac
done

if ! command -v rofi >/dev/null 2>&1; then
	printf '需要 rofi\n' >&2
	exit 1
fi

# rofi 的 -format i 给出被选中项的下标，靠它把「显示文字」和「动作」解耦，
# 不用解析图标字符，也不会因为标签里带空格而错位。
# 主题里的 window 宽度是按 3 个图标调的，项数不同会溢出（图标被截成省略号），
# 所以宽度按项数现算。
_pick() { # <提示> <行...>  → 打印下标
	local prompt="$1" width
	shift
	width=$(($# * 112 + 40))
	printf '%s\n' "$@" |
		rofi -dmenu -theme omakase-powermenu -theme-str "window { width: ${width}px; }" \
			-format i -p "$prompt" -selected-row 0
}

# rofi 异常时可能给出空、非数字或越界下标，直接索引会在 set -u 下报错退出
_valid_index() { # <下标> <元素个数>
	case "${1:-}" in '' | *[!0-9]*) return 1 ;; esac
	[ "$1" -lt "$2" ]
}

_confirm() { # <提示> → 0 = 确认
	local answer
	answer="$(printf '否\n是\n' | rofi -dmenu -theme omakase-powermenu -p "$1")" || return 1
	[ "$answer" = "是" ]
}

_uptime_hours() {
	local up
	up="$(awk '{printf "%.1f", $1 / 3600}' /proc/uptime 2>/dev/null)" || up="?"
	printf '%s' "${up:-?}"
}

_logout() {
	if [ -n "${XDG_SESSION_ID:-}" ] && loginctl terminate-session "$XDG_SESSION_ID" 2>/dev/null; then
		return 0
	fi
	# 没有 logind 会话号时退回「让窗口管理器退出」，效果上等于注销当前桌面
	bspc quit 2>/dev/null ||
		{ printf '无法注销：没有可用的 logind 会话或 bspc\n' >&2; return 1; }
}

_run() {
	# OMAKASE_DRY_RUN=1 时只打印，不真的关机/重启（测试夹具误选第一项也不会把机器关掉）
	if [ "${OMAKASE_DRY_RUN:-0}" = 1 ]; then
		printf '[dry-run] %s\n' "$1" >&2
		return 0
	fi
	case "$1" in
		poweroff) systemctl poweroff ;;
		reboot) systemctl reboot ;;
		suspend) systemctl suspend ;;
		lock) "$OMAKASE_HOME/bin/omakase" screensaver show ;;
		logout) _logout ;;
		win) exec reboot2win ;;
		bios) exec reboot2bios ;;
		*)
			printf '未知动作: %s\n' "$1" >&2
			return 1
			;;
	esac
}

# 动作失败（多半是 polkit 拒绝）要能看见，否则菜单像没反应
_run_or_notify() {
	if ! _run "$1"; then
		printf '动作执行失败: %s（权限被拒？）\n' "$1" >&2
		notify_error "电源菜单：动作执行失败（$1）" 2>/dev/null || true
		return 1
	fi
}

# 与原先一致：一级菜单只有关机 / 重启 / 高级三项
main_menu() {
	local -a ids=(poweroff reboot more)
	local -a labels=(关机 重启 高级)
	# 菜单项只放图标：rasi 里的 element 是 38x38 的固定方格，
	# 加上文字会溢出成省略号（图标也一起被截掉）。文字只用在确认提示里。
	local -a rows=("$I_POWER" "$I_REBOOT" "$I_MORE")

	local idx action
	idx="$(_pick "开机 $(_uptime_hours) 小时" "${rows[@]}")" || exit 0
	_valid_index "$idx" "${#ids[@]}" || exit 0
	action="${ids[$idx]}"

	if [ "$action" = more ]; then
		return 1 # 1 = 去高级菜单（不是出错）
	fi

	case "$action" in
		poweroff | reboot)
			if [ "$CONFIRM" = 1 ]; then
				_confirm "确认${labels[$idx]}？" || exit 0
			fi
			;;
	esac
	_run_or_notify "$action" || true
	exit 0 # 动作交给系统后菜单就关掉，不再弹回来
}

advanced_menu() {
	local -a ids=() rows=()
	local item icon
	# 项与顺序来自 powermenu_advanced；未知项与缺命令的项跳过
	while IFS= read -r item; do
		case "$item" in
			lock) icon="$I_LOCK" ;;
			logout) icon="$I_LOGOUT" ;;
			suspend) icon="$I_SUSPEND" ;;
			win) icon="$I_WIN" ;;
			bios) icon="$I_BIOS" ;;
			back) icon="$I_BACK" ;;
			'')
				continue
				;;
			*)
				printf 'powermenu_advanced 里有未知项：%s（可选：lock logout suspend win bios back）\n' "$item" >&2
				continue
				;;
			esac
		# win / bios 还要求使用者自己装好对应工具
		case "$item" in
			win)
				command -v reboot2win >/dev/null 2>&1 || {
					printf 'powermenu_advanced 含 win，但找不到 reboot2win，已跳过这一项\n' >&2
					continue
				}
				;;
			bios)
				command -v reboot2bios >/dev/null 2>&1 || {
					printf 'powermenu_advanced 含 bios，但找不到 reboot2bios，已跳过这一项\n' >&2
					continue
				}
				;;
			esac
		ids+=("$item")
		rows+=("$icon")
	done < <(omakase_conf_list powermenu_advanced)

	if [ "${#ids[@]}" -eq 0 ]; then
		printf 'powermenu_advanced 为空，没有可显示的高级项\n' >&2
		main_menu
		return
	fi

	local idx action
	idx="$(_pick "高级选项" "${rows[@]}")" || exit 0
	_valid_index "$idx" "${#ids[@]}" || exit 0
	action="${ids[$idx]}"

	if [ "$action" = back ]; then
		return 1 # 1 = 回主菜单
	fi
	if [ "$CONFIRM" = 1 ] && [ "$action" = logout ]; then
		_confirm "确认注销？" || exit 0
	fi
	_run_or_notify "$action" || true
	exit 0
}

# 两个菜单用循环切换：返回 1 才换另一个，执行完动作就退出
show_advanced="$ADVANCED"
while :; do
	if [ "$show_advanced" = 1 ]; then
		advanced_menu && exit 0
		show_advanced=0
	else
		main_menu && exit 0
		show_advanced=1
	fi
done
