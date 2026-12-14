#!/usr/bin/env bash
# doctor 的配置自省：键枚举、重复键、默认值（逻辑在 doctor.sh 里，只给 doctor 用）

set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

isolate
source "$OMAKASE_HOME/lib/core/import.sh"
import config
source "$OMAKASE_HOME/lib/doctor.sh"

echo "键枚举"
keys="$(doctor_conf_keys)"
has "keys 含 screensaver_idle_seconds" "$keys" "screensaver_idle_seconds"
has "keys 含 locker_command" "$keys" "locker_command"

echo "默认值（只看 defaults）"
eq "doctor_conf_default 返回声明值" "5" "$(doctor_conf_default volume_step)"
T="$TEST_BASE/trailws"
mkdir -p "$T/omakase/plugins/x"
printf 'trail_key=7   \n' > "$T/omakase/plugins/x/defaults.conf"
eq "默认值去掉行尾空白" "7" "$(OMAKASE_PLUGIN_USER_DIR="$T/omakase/plugins" doctor_conf_default trail_key)"

echo "重复键"
dupdir="$TEST_BASE/dup"
mkdir -p "$dupdir/a" "$dupdir/b"
printf 'k=1\n' > "$dupdir/a/defaults.conf"
printf 'k=2\n' > "$dupdir/b/defaults.conf"
has "重复 key 被检出" "$(OMAKASE_PLUGIN_REPO_DIR="$dupdir" doctor_conf_duplicate_keys)" "k"

echo "本地覆盖不影响默认值"
mkdir -p "$(dirname "$OMAKASE_CONF_LOCAL_FILE")"
printf 'volume_step=9\n' > "$OMAKASE_CONF_LOCAL_FILE"
eq "local 覆盖后默认值仍是 5" "5" "$(doctor_conf_default volume_step)"
eq "omakase_conf 读到覆盖值 9" "9" "$(omakase_conf volume_step)"

finish
