#!/usr/bin/env bash
# shellcheck disable=SC1090,SC2155   # 上游在 .shellcheckrc 里关掉同样的两条
# core/import.sh - 模块化导入
#
# 取自 bashlet 的 lib/std/import.sh（MIT），实现与上游保持一致：
# 版本检查、`readonly _LIB_DIR`、`__loaded_modules` 去重、接管 `source`。
# 名字撞车警告：Debian 上 ImageMagick 的截图工具也叫 `import`。任何 `import X` 如果在
# 没加载本文件的进程里执行，bash 会去 PATH 找到它——抓指针、光标变十字、等一次点击。
# 所以入口必须 source 本文件；测试里额外 `export -f import` 让子 bash 也继承。
# 与本项目的差异只有：
#   - 模块根是 lib/（上游是 lib/），所以 import 写 `import log config` / `import api/notify`
#   - 去掉了上游的 `.env()`（本项目没有 .env 约定）

[[ $((BASH_VERSINFO[0] * 100 + BASH_VERSINFO[1])) -lt 403 ]] && {
  echo "requires Bash 4.3+, current ${BASH_VERSINFO[0]}.${BASH_VERSINFO[1]}" >&2
  exit 1
} || true

declare -p __loaded_modules &>/dev/null 2>&1 && return 0
_LIB_DIR="${BASH_SOURCE[0]%/*}"
[[ $_LIB_DIR == /* ]] && _LIB_DIR="${_LIB_DIR%/*}" || _LIB_DIR="$(cd "$_LIB_DIR/.." && pwd)"
readonly _LIB_DIR
declare -ga __loaded_modules=("$_LIB_DIR/core/import.sh")

source() {
  local mod="$1"

  [[ $mod == */* ]] || mod="$PWD/$mod"
  [[ $mod == /* ]] || mod="$(cd "${mod%/*}" && pwd)/${mod##*/}"

  [[ " ${__loaded_modules[*]} " == *" $mod "* ]] && return 0
  . "$mod" || return $?
  __loaded_modules+=("$mod")
}

import() {
  local mod
  for mod in "$@"; do
    [[ $mod == /* ]] || mod="$_LIB_DIR/$mod"
    [[ -f "${mod}.sh" ]] && source "${mod}.sh" || { [[ -f ${mod} ]] && source "$mod"; } || return 1
  done
}
