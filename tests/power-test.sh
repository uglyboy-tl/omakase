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

echo "screensaver：按 Chromium 名单找服务"
export PATH="$STUB:$PATH"

# 一个都没有：pgrep 说 xscreensaver 没跑，dbus-send 说名字都没人占
cat > "$STUB/pgrep" << EOF
#!/usr/bin/env bash
exit 1
EOF
cat > "$STUB/dbus-send" << EOF
#!/usr/bin/env bash
case "\$*" in
  *NameHasOwner*) echo '   boolean false' ;;
  *) printf '%s\\n' "\$*" >> "$TEST_BASE/dbus.log" ;;
esac
EOF
chmod +x "$STUB/pgrep" "$STUB/dbus-send"

eq "没有屏保服务时 --needed 返回 0" "0" "$(
  "$POWER_CLI" screensaver --needed > /dev/null 2>&1
  echo $?
)"
eq "没有屏保服务时 --status 返回 1" "1" "$(
  "$POWER_CLI" screensaver --status > /dev/null 2>&1
  echo $?
)"

# 有服务：NameHasOwner 只对 TARGET 回 true，其余动作记进 dbus.log
cat > "$STUB/dbus-send" << EOF
#!/usr/bin/env bash
case "\$*" in
  *NameHasOwner*)
    case "\$*" in
      *"string:\${TARGET:-}"*) echo '   boolean true' ;;
      *) echo '   boolean false' ;;
    esac
    ;;
  *GetActiveTime*) echo '   uint32 12' ;;
  *) printf '%s\\n' "\$*" >> "$TEST_BASE/dbus.log" ;;
esac
EOF
chmod +x "$STUB/dbus-send"

eq "有服务时 --needed 返回 1" "1" "$(
  TARGET=org.freedesktop.ScreenSaver "$POWER_CLI" screensaver --needed > /dev/null 2>&1
  echo $?
)"
has "--status 报出服务名与秒数" "$(
  TARGET=org.freedesktop.ScreenSaver "$POWER_CLI" screensaver --status 2>&1
)" "org.freedesktop.ScreenSaver，屏保已激活 12 秒"

expect_start() {
  case "$1" in
    org.freedesktop.ScreenSaver | org.gnome.ScreenSaver) echo Activate ;;
    *) echo "SetActive boolean:true" ;;
  esac
}
expect_stop() {
  case "$1" in
    org.freedesktop.ScreenSaver) echo SimulateUserActivity ;;
    org.gnome.ScreenSaver) echo Deactivate ;;
    *) echo "SetActive boolean:false" ;;
  esac
}
for target in org.freedesktop.ScreenSaver org.cinnamon.ScreenSaver org.gnome.ScreenSaver \
  org.mate.ScreenSaver org.xfce.ScreenSaver; do
  rm -f "$TEST_BASE/dbus.log"
  TARGET="$target" "$POWER_CLI" screensaver --start > /dev/null 2>&1
  has "$target 的 --start 调 $(expect_start "$target")" "$(cat "$TEST_BASE/dbus.log")" ".$(expect_start "$target")"
  rm -f "$TEST_BASE/dbus.log"
  TARGET="$target" "$POWER_CLI" screensaver --lock > /dev/null 2>&1
  has "$target 的 --lock 调 Lock" "$(cat "$TEST_BASE/dbus.log")" ".Lock"
  rm -f "$TEST_BASE/dbus.log"
  TARGET="$target" "$POWER_CLI" screensaver --stop > /dev/null 2>&1
  has "$target 的 --stop 调 $(expect_stop "$target")" "$(cat "$TEST_BASE/dbus.log")" ".$(expect_stop "$target")"
done

echo "screensaver：xscreensaver 优先"
cat > "$STUB/pgrep" << EOF
#!/usr/bin/env bash
exit 0
EOF
cat > "$STUB/xscreensaver-command" << EOF
#!/usr/bin/env bash
printf 'xsc %s\\n' "\$*" >> "$TEST_BASE/xsc.log"
EOF
chmod +x "$STUB/pgrep" "$STUB/xscreensaver-command"
eq "xscreensaver 在跑时 --needed 返回 1" "1" "$(
  "$POWER_CLI" screensaver --needed > /dev/null 2>&1
  echo $?
)"
for pair in "start:-activate" "lock:-lock" "stop:-deactivate"; do
  rm -f "$TEST_BASE/xsc.log"
  "$POWER_CLI" screensaver "--${pair%%:*}" > /dev/null 2>&1
  has "xscreensaver 的 --${pair%%:*} 调 ${pair#*:}" "$(cat "$TEST_BASE/xsc.log")" "xsc ${pair#*:}"
done

echo "power lock：没有认证锁时交给屏保服务的 Lock"
cat > "$STUB/pgrep" << EOF
#!/usr/bin/env bash
exit 1
EOF
chmod +x "$STUB/pgrep"
rm -f "$TEST_BASE/dbus.log"
TARGET=org.freedesktop.ScreenSaver OMAKASE_DRY_RUN=0 "$POWER_CLI" lock > /dev/null 2>&1
eq "power lock 返回 0" "0" "$?"
has "power lock 走 D-Bus Lock" "$(cat "$TEST_BASE/dbus.log" 2> /dev/null || true)" \
  "org.freedesktop.ScreenSaver.Lock"

finish
