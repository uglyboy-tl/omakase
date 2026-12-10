#!/usr/bin/env bash
# 电源动作：dry-run 只打印、参数校验、动作映射（后端全部 stub）

set -uo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
isolate

STUB="$TEST_BASE/bin"
mkdir -p "$STUB"

# 记录调用参数的 stub：绝不会真的关机/重启
stub() {
  cat > "$STUB/$1" << EOF
#!/usr/bin/env bash
printf '%s %s\n' "$1" "\$*" >> "$TEST_BASE/calls.log"
exit 0
EOF
  chmod +x "$STUB/$1"
}
stub systemctl
stub loginctl
stub bspc
export PATH="$STUB:$PATH" # 动作只打到 stub，不碰真实 systemd

POWER_CLI="$OMAKASE_HOME/lib/api/power/api.sh"

echo "power：dry-run 一律不动手"
for action in shutdown reboot bios suspend hibernate logout lock; do
  rm -f "$TEST_BASE/calls.log"
  msg="$(OMAKASE_DRY_RUN=1 "$POWER_CLI" "$action" 2>&1)"
  eq "dry-run $action 只打印" "[dry-run] power $action" "$msg"
  lacks "dry-run $action 没调用任何命令" "$(cat "$TEST_BASE/calls.log" 2> /dev/null || true)" "systemctl"
done

echo "power：动作映射"
rm -f "$TEST_BASE/calls.log"
OMAKASE_DRY_RUN=0 "$POWER_CLI" shutdown > /dev/null 2>&1
has "shutdown → systemctl poweroff" "$(cat "$TEST_BASE/calls.log" 2> /dev/null || true)" "systemctl poweroff"

rm -f "$TEST_BASE/calls.log"
OMAKASE_DRY_RUN=0 "$POWER_CLI" reboot > /dev/null 2>&1
has "reboot → systemctl reboot" "$(cat "$TEST_BASE/calls.log" 2> /dev/null || true)" "systemctl reboot"

rm -f "$TEST_BASE/calls.log"
OMAKASE_DRY_RUN=0 "$POWER_CLI" suspend > /dev/null 2>&1
has "suspend → systemctl suspend" "$(cat "$TEST_BASE/calls.log" 2> /dev/null || true)" "systemctl suspend"

rm -f "$TEST_BASE/calls.log"
OMAKASE_DRY_RUN=0 "$POWER_CLI" hibernate > /dev/null 2>&1
has "hibernate → systemctl hibernate" "$(cat "$TEST_BASE/calls.log" 2> /dev/null || true)" "systemctl hibernate"

echo "power：注销优先 logind 会话"
rm -f "$TEST_BASE/calls.log"
XDG_SESSION_ID=7 OMAKASE_DRY_RUN=0 "$POWER_CLI" logout > /dev/null 2>&1
has "有会话号时 terminate-session" "$(cat "$TEST_BASE/calls.log" 2> /dev/null || true)" "loginctl terminate-session 7"

echo "power：bios 走 systemd 固件设置"
rm -f "$TEST_BASE/calls.log"
OMAKASE_DRY_RUN=0 "$POWER_CLI" bios > /dev/null 2>&1
has "bios → reboot --firmware-setup" "$(cat "$TEST_BASE/calls.log" 2> /dev/null || true)" "systemctl reboot --firmware-setup"

echo "power：命令行入口"
eq "power --help 返回 0" "0" "$(
  "$POWER_CLI" --help > /dev/null 2>&1
  echo $?
)"
out="$(OMAKASE_DRY_RUN=1 "$POWER_CLI" shutdown 2>&1)"
eq "power shutdown 走 dry-run" "[dry-run] power shutdown" "$out"
out="$("$POWER_CLI" shutdown --dry-run 2>&1)"
eq "--dry-run 选项同样只打印" "[dry-run] power shutdown" "$out"
eq "未知动作返回 1" "1" "$(
  "$POWER_CLI" nope > /dev/null 2>&1
  echo $?
)"
eq "动作不接受位置参数" "1" "$(
  OMAKASE_DRY_RUN=1 "$POWER_CLI" shutdown extra > /dev/null 2>&1
  echo $?
)"
eq "screensaver 选项可用" "0" "$(
  "$POWER_CLI" screensaver --status > /dev/null 2>&1
  echo $?
)"

finish
