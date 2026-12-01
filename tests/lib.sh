#!/usr/bin/env bash
# tests/lib.sh - 用例共用的断言与隔离环境

: "${OMAKASE_HOME:=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
export OMAKASE_HOME

_fail=0

ok() { printf '  ok   %s\n' "$*"; }
bad() { printf '  FAIL %s\n' "$*" >&2; _fail=$((_fail + 1)); }

eq() { # <描述> <期望> <实际>
  if [ "$2" = "$3" ]; then ok "$1"; else bad "$1（期望 [$2]，实际 [$3]）"; fi
}

has() { # <描述> <文本> <子串>
  case "$2" in
    *"$3"*) ok "$1" ;;
    *) bad "$1（未找到 [$3]）" ;;
  esac
}

lacks() { # <描述> <文本> <子串>
  case "$2" in
    *"$3"*) bad "$1（不应出现 [$3]）" ;;
    *) ok "$1" ;;
  esac
}

check() { # <描述> <命令...>
  local desc="$1"
  shift
  if "$@" >/dev/null 2>&1; then ok "$desc"; else bad "$desc"; fi
}

finish() {
  [ "$_fail" -eq 0 ] || exit 1
}

# 把 XDG 目录全部指到临时目录，避免碰到真实配置。
# 必须直接调用（不要放进 $(...)），否则 export 只作用于子 shell。
isolate() {
  TEST_BASE="$(mktemp -d)"
  trap 'rm -rf "$TEST_BASE"' EXIT
  export XDG_CONFIG_HOME="$TEST_BASE/config"
  export XDG_DATA_HOME="$TEST_BASE/data"
  export XDG_STATE_HOME="$TEST_BASE/state"
  export XDG_CACHE_HOME="$TEST_BASE/cache"
  export OMAKASE_CONFIG_HOME="$XDG_CONFIG_HOME"
  export OMAKASE_STATE_HOME="$XDG_STATE_HOME"
  export OMAKASE_DATA_HOME="$XDG_DATA_HOME"
  export OMAKASE_CONF_LOCAL="$XDG_CONFIG_HOME/omakase/local.conf"
  mkdir -p "$XDG_CONFIG_HOME" "$XDG_DATA_HOME" "$XDG_STATE_HOME" "$XDG_CACHE_HOME"
}
