#!/usr/bin/env bash
# 开关面：插件目录里的 toggle 文件即声明；requires 由脚本自己答
# 状态默认关，只有 toggle 返回 0 才落盘

set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

isolate

export PLUGINS_REPO_DIR="$TEST_BASE/plugins"
export PLUGINS_USER_DIR="$TEST_BASE/none"
export PLUGINS_CONF="$TEST_BASE/plugins.conf"
export PLUGIN_TOGGLE_DIR="$TEST_BASE/state"
mkdir -p "$PLUGINS_REPO_DIR"

plugin() { # <id> <conf 内容> [toggle 脚本]
  mkdir -p "$PLUGINS_REPO_DIR/$1"
  printf '%s\n' "$2" > "$PLUGINS_REPO_DIR/$1/plugin.conf"
  [ -z "${3:-}" ] && return 0
  printf '%s\n' "$3" > "$PLUGINS_REPO_DIR/$1/toggle"
  chmod +x "$PLUGINS_REPO_DIR/$1/toggle"
}

plugin plain "id=plain
name=普通开关" '#!/bin/sh
case "${1:-}" in requires) exit 0 ;; 0|1) exit 0 ;; esac'

plugin ghost "id=ghost
name=缺依赖" '#!/bin/sh
case "${1:-}" in requires) echo "definitely_missing also_missing" ;; 0|1) exit 0 ;; esac'

plugin broken "id=broken
name=失败" '#!/bin/sh
case "${1:-}" in 0|1) echo boom >&2; exit 1 ;; esac'

plugin only_conf "id=empty
name=空插件"

source "$OMAKASE_HOME/lib/core/import.sh"
import plugin/toggle plugin/validate
# 测试辅助：读状态到 stdout
tstate() {
  _toggle_read_state "$1"
  printf '%s' "$_TOGGLE_STATE"
}
_toggle_list_ids() { _toggle_list | cut -f1; }
# _toggle_check_deps 约定调用方先 plugin_find，测试辅助照样先定位
_toggle_check_deps_echo() {
  plugin_find "$1" || return 0
  _toggle_check_deps || true
  printf '%s' "$_TOGGLE_MISSING"
}
tmissing() {
  plugin_find "$1" || {
    printf '找不到插件目录：%s' "$1"; return 0
  }
  _toggle_check_deps || true
  printf '%s' "$_TOGGLE_MISSING"
}

echo "发现：有 toggle 才是开关"
eq "三个目录带 toggle" "3" "$(ls "$PLUGINS_REPO_DIR"/*/toggle 2> /dev/null | wc -l)"
eq "缺依赖的开关不进列表" "2" "$(_toggle_list_ids | wc -l)"
eq "缺依赖的不进列表" "2" "$(_toggle_list | wc -l)"
has "普通开关在列" "$(_toggle_list_ids)" "plain"
lacks "空插件不是开关" "$(_toggle_list_ids)" "empty"
eq "列表三列格式" "plain	普通开关	0" "$(_toggle_list | grep '^plain')"

echo "默认关"
eq "没有状态文件就是 0" "0" "$(tstate plain)"

echo "依赖由脚本声明"
eq "读到 requires" "definitely_missing also_missing" "$(_toggle_check_deps_echo ghost)"
eq "缺依赖逐项列出" "2" "$(tmissing ghost | wc -w)"
eq "齐全时为空" "" "$(tmissing plain)"

echo "缺依赖不许开"
if _toggle_set ghost 1 > /dev/null 2>&1; then
  bad "缺依赖时开启应返回非 0"
else
  ok "缺依赖时开启返回非 0"
fi
check "缺依赖时没有写状态" test ! -f "$PLUGIN_TOGGLE_DIR/ghost.toggle"
has "提示里列出缺失依赖" "$(_toggle_set ghost 1 2>&1)" "definitely_missing also_missing"
if _toggle_set ghost 0 > /dev/null 2>&1; then ok "缺依赖也能关"; else bad "关应总是允许"; fi

echo "脚本失败不落状态"
if _toggle_set broken 1 > /dev/null 2>&1; then bad "应用失败应返回非 0"; else ok "应用失败返回非 0"; fi
check "应用失败没有写状态" test ! -f "$PLUGIN_TOGGLE_DIR/broken.toggle"

echo "开关与重启"
eq "设置成功返回 0" "0" "$(
  _toggle_set plain 1 > /dev/null 2>&1
  echo $?
)"
eq "状态落盘" "1" "$(tstate plain)"
eq "翻转回 0" "0" "$(
  _toggle_flip plain > /dev/null
  tstate plain
)"

echo "登录重放只碰状态为 1 的"
plugin marked "id=marked
name=记一笔" '#!/bin/sh
case "${1:-}" in requires) exit 0 ;; 0|1) printf "%s\\n" "$1" >> "$MARK_LOG" ;; esac'
MARK_LOG="$TEST_BASE/apply.log"
export MARK_LOG
rm -f "$MARK_LOG"
_toggle_set marked 1 > /dev/null
_toggle_set plain 0 > /dev/null
rm -f "$MARK_LOG" # 上面那次 set 也会记一行，重放只看之后的
plugin_toggle_apply_all settle > /dev/null 2>&1
eq "重放后仍是 1" "1" "$(tstate marked)"
eq "只有状态 1 的被重放" "1" "$(wc -l < "$MARK_LOG" 2> /dev/null || echo 0)"
eq "重放传的是 1" "1" "$(cat "$MARK_LOG" 2> /dev/null)"

echo "校验：坏 toggle 被拦下"
mkdir -p "$PLUGINS_REPO_DIR/noexec"
printf 'id=noexec\nname=Noexec\n' > "$PLUGINS_REPO_DIR/noexec/plugin.conf"
printf '#!/bin/sh\nexit 0\n' > "$PLUGINS_REPO_DIR/noexec/toggle"
has "toggle 不可执行" "$(plugin_validate noexec)" "toggle 不可执行"
chmod +x "$PLUGINS_REPO_DIR/noexec/toggle"
printf '#!/bin/sh\nexit 3\n' > "$PLUGINS_REPO_DIR/noexec/toggle"
has "requires 非 0" "$(plugin_validate noexec)" "toggle requires 返回非 0"

echo "第三方开关要先启用"
export PLUGINS_USER_DIR="$TEST_BASE/user"
mkdir -p "$PLUGINS_USER_DIR/third"
printf 'id=third\nname=第三方\n' > "$PLUGINS_USER_DIR/third/plugin.conf"
printf '#!/bin/sh\ncase "${1:-}" in requires) exit 0 ;; 0|1) exit 0 ;; esac\n' > "$PLUGINS_USER_DIR/third/toggle"
chmod +x "$PLUGINS_USER_DIR/third/toggle"
if _toggle_set third 1 > /dev/null 2>&1; then
  bad "未启用的第三方不许开"
else
  ok "未启用的第三方不许开"
fi
finish
