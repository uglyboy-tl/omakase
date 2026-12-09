#!/usr/bin/env bash
# log-test.sh - 日志：写盘格式、按大小轮转、非交互输出的重定向

set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
isolate
source "$OMAKASE_HOME/lib/core/import.sh"
import log core/console

echo "写盘"
eq "log.path 形态" "$XDG_STATE_HOME/omakase/logs/app.log" "$(log.path app)"
log.write app "第一行"
log.write app "第二行"
app_log="$(log.path app)"
eq "两行都追加进去" "2" "$(wc -l < "$app_log")"
printf -v today '%(%F)T' -1
has "行首是日期" "$(head -1 "$app_log")" "$today"
has "第二行内容原样" "$(tail -1 "$app_log")" "第二行"

echo "轮转"
small="$(log.path small)"
printf 'x\n' > "$small"
log.trim "$small"
eq "没超上限时不动" "x" "$(cat "$small")"

big="$(log.path big)"
yes "2026-01-01 00:00:00 填充行 filler filler" | head -9000 > "$big"
log.trim "$big"
check "超限后被截到保留上限以内" test "$(stat -c %s "$big")" -le 131072
has "首行是完整行（被切开的那截已丢弃）" "$(head -1 "$big")" "2026-01-01 00:00:00"
check "不留临时文件" test ! -e "$big.trim"

echo "非交互输出"
( log.redirect pipelog; echo "管道里的输出" ) | cat >/dev/null
has "管道时改写到日志" "$(cat "$(log.path pipelog)" 2>/dev/null)" "管道里的输出"

out="$TEST_BASE/caller.txt"
( log.redirect keeplog; echo "给调用方" ) > "$out"
eq "调用方显式 > file 时不抢" "给调用方" "$(cat "$out")"
check "此时不写日志文件" test ! -e "$(log.path keeplog)"

finish
