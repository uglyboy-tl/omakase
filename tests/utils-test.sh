#!/usr/bin/env bash
# python 小工具：sxhkd 花括号展开、TSV 宽度对齐

set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

isolate
SXHKD_PY="$OMAKASE_HOME/lib/python/sxhkd_shortcuts.py"
ALIGN_PY="$OMAKASE_HOME/lib/python/column_align.py"

fixture="$TEST_BASE/sxhkdrc"
cat > "$fixture" << 'EOF'
# 注释不算键位
super + Return
	alacritty

XF86Audio{RaiseVolume,LowerVolume,Mute}
	omakase volume {up,down,mute}

super + {1-3}
	bspc desktop -f {1-3}
EOF

echo "sxhkd 花括号展开"
out="$("$SXHKD_PY" "$fixture" | cut -f2-)"
eq "3 条键位展开成 7 行" "7" "$(printf '%s\n' "$out" | wc -l)"
has "音量键按序展开" "$out" "XF86AudioRaiseVolume	omakase volume up"
has "桌面范围展开" "$out" "super + 3	bspc desktop -f 3"
lacks "注释被跳过" "$out" "# 注释"

echo "花括号组数不等时不崩（键组多于命令组 / 反之）"
lopsided="$TEST_BASE/lopsided.sxhkd"
mkdir -p "$(dirname "$lopsided")"
cat > "$lopsided" << 'EOF'
super + {1,2,3}
	foo {a,b}

alt + {4,5}
	bar {x,y,z}
EOF
raw="$("$SXHKD_PY" "$lopsided" 2>&1)"
eq "退出码为 0" "0" "$?"
out="$(printf '%s\n' "$raw" | cut -f2-)"
lacks "没有 traceback" "$out" "Traceback"
eq "键组多于命令组时按序回绕" "3" "$(printf '%s\n' "$out" | grep -c '^super + ')"
has "第三项复用命令组第一项" "$out" "super + 3	foo a"
has "命令组多于键组时只取前几个" "$out" "alt + 4	bar x"

echo "TSV 宽度对齐（CJK 记 2 列）"
aligned="$(printf '%s\n' "a	中文	x" "bbbb	dddd	y" | python3 "$ALIGN_PY")"
eq "两列都按显示宽度补到同宽" "2" "$(printf '%s\n' "$aligned" | sed 's/  .*//' | awk '{print length($0)}' | sort -u | wc -l)"
has "第一行保留尾部列" "$(printf '%s\n' "$aligned" | head -n1)" "x"
has "第二行保留尾部列" "$(printf '%s\n' "$aligned" | tail -n1)" "y"

echo "入口脚本不依赖外部环境变量"
# polybar 点击、systemd unit 起来时没有 OMAKASE_HOME，set -u 会把它当致命错误
if env -i HOME="$HOME" PATH=/usr/local/bin:/usr/bin:/bin "$OMAKASE_HOME/bin/omakase" -v > /dev/null 2>&1; then
  ok "空环境下 omakase -v 可用"
else
  bad "空环境下 omakase -v 应可用"
fi

echo "空输入不报错"
if printf '' | python3 "$ALIGN_PY" > /dev/null 2>&1; then ok "空输入退出 0"; else bad "空输入退出 0"; fi

finish
