#!/usr/bin/env bash
# 键位来源：sxhkd 实际加载的文件标签为空，插件片段标签取插件自己的 name

set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

isolate

SXHKD_DIR="$TEST_BASE/sxhkd"
PLUGINS_REPO="$TEST_BASE/plugins-repo"
export SXHKD_CONF_DIR="$SXHKD_DIR"
export PLUGINS_REPO_DIR="$PLUGINS_REPO"
export PLUGINS_USER_DIR="$TEST_BASE/plugins-user"
mkdir -p "$SXHKD_DIR/conf.d" "$PLUGINS_REPO/withlabel" "$PLUGINS_REPO/nolabel"

printf 'super + a\n\techo a\n' > "$SXHKD_DIR/sxhkdrc"
printf 'super + b\n\techo b\n' > "$SXHKD_DIR/conf.d/extra.sxhkd"

mk_plugin() { # <目录> <id> [name=...]
  printf 'id=%s\n%sbin=impl\n' "$2" "${3:-}" > "$PLUGINS_REPO/$1/plugin.conf"
  printf '#!/bin/sh\nexit 0\n' > "$PLUGINS_REPO/$1/impl"
  chmod +x "$PLUGINS_REPO/$1/impl"
  printf 'super + %s\n\tomakase plugin run %s\n' "${2:0:1}" "$2" > "$PLUGINS_REPO/$1/bindings.sxhkd"
}

mk_plugin withlabel withlabel 'name=带标签
'
mk_plugin nolabel nolabel

source "$OMAKASE_HOME/lib/core/import.sh"
import ui-keys

echo "键位来源与标签"
files="$(_keys_files)"
has "sxhkdrc 没有标签" "$files" "$SXHKD_DIR/sxhkdrc	"
has "conf.d 片段没有标签" "$files" "$SXHKD_DIR/conf.d/extra.sxhkd	"
has "插件片段带自己的 name" "$files" "$PLUGINS_REPO/withlabel/bindings.sxhkd	带标签"
has "没写 name 的插件片段标签为空" "$files" "$PLUGINS_REPO/nolabel/bindings.sxhkd	"

echo "keys_rows 把标签当说明"
# 没有标签的键位默认不出，--all 才列
rows="$(KEYS_SHOW_ALL=1 keys_rows)"
has "插件键位用插件名当说明" "$rows" "带标签"
has "sxhkdrc 里的键位也在" "$rows" "echo a"

finish
