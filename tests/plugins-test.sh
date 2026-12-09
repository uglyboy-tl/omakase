#!/usr/bin/env bash
# tests/plugins-test.sh - 插件引擎：发现/覆盖、第一方与第三方分流、校验、生成物、dispatch

set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

isolate

REPO="$TEST_BASE/repo-plugins"
USER="$TEST_BASE/user-plugins"
export PLUGINS_REPO_DIR="$REPO"
export PLUGINS_USER_DIR="$USER"
export PLUGINS_CONF="$XDG_CONFIG_HOME/omakase/plugins.conf"
export PLUGINS_POLYBAR_OUT="$XDG_CONFIG_HOME/omakase/polybar/plugins.ini"
export PLUGINS_SXHKD_OUT="$XDG_CONFIG_HOME/omakase/hooks/plugins.sxhkd"
mkdir -p "$REPO" "$USER"

mk_plugin() { # <目录> <id> [额外字段...]
  local dir="$1" id="$2"
  shift 2
  mkdir -p "$dir/$id"
  {
    printf 'id=%s\nname=%s\n' "$id" "$id"
    [ $# -gt 0 ] && printf '%s\n' "$@"
    printf 'bin=impl\n'
  } > "$dir/$id/plugin.conf"
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*"\n' > "$dir/$id/impl"
  chmod +x "$dir/$id/impl"
}

# 第一方：随仓库静态装配
mk_plugin "$REPO" alpha
mk_plugin "$REPO" beta 'requires=definitely_not_a_command'
mk_plugin "$REPO" anydep 'requires=definitely_not_a_command|bash'
mk_plugin "$REPO" shared
mk_plugin "$REPO" barp
printf '[module/barp]\ntype = custom/text\n' > "$REPO/barp/polybar.ini"
mk_plugin "$REPO" menup 'menu_label=插件菜单'
mk_plugin "$REPO" fieldy
cat > "$REPO/fieldy/plugin.conf" <<'EOF'
# 注释行
id=fieldy
name=字段  测试
menu_label=字段菜单
bin=impl
EOF

# 第三方：只有这些进合并生成物
mk_plugin "$USER" gamma
mk_plugin "$USER" delta 'menu_label=第三方项'
printf '[module/delta]\ntype = custom/text\ncontent = hi\n' > "$USER/delta/polybar.ini"
printf 'super + y\n\tomakase plugin run delta\n' > "$USER/delta/bindings.sxhkd"
mk_plugin "$USER" shared
printf 'id=shared\nname=用户版\nbin=impl\n' > "$USER/shared/plugin.conf"
# 目录名与 id 无关时的覆盖：目录叫 other-dir，id 是 barp（第一方 bar 模块插件）
mk_plugin "$USER" other-dir
printf 'id=barp\nname=用户改过的 barp\nbin=impl\n' > "$USER/other-dir/plugin.conf"

# 目录名与 id 无关：目录随便叫什么，身份只看 plugin.conf 的 id
mk_plugin "$USER" renamed-dir
printf 'id=oddname\nname=目录名无关\nbin=impl\n' > "$USER/renamed-dir/plugin.conf"

source "$OMAKASE_HOME/lib/core/import.sh"
source "$OMAKASE_HOME/lib/plugins.sh"

# --- 发现与来源 --------------------------------------------------------------
ids="$(plugin_ids | sort | tr '\n' ' ')"
eq "发现全部插件" "alpha anydep barp beta delta fieldy gamma menup oddname shared " "$ids"
check "同名时用户目录优先" test "$USER/shared" = "$(plugin_dir shared)"
eq "被覆盖的算第三方" "disabled" "$(plugin_state shared)"
eq "目录名与 id 不同也按 id 发现" "$USER/renamed-dir" "$(plugin_dir oddname)"
eq "目录改名后仍能按 id 覆盖第一方" "$USER/other-dir" "$(plugin_dir barp)"
eq "字段跟 id 走" "目录名无关" "$(plugin_field oddname name)"

check "第一方判定" plugin_first_party alpha
if plugin_first_party gamma; then bad "第三方不该算第一方"; else ok "第三方判定"; fi

eq "读取字段（保留内部空格、去掉行尾空白）" "字段  测试" "$(plugin_field fieldy name)"

# --- 槽位由目录内容推断 -------------------------------------------------------
mk_plugin "$REPO" kbar
printf '[module/kbar]\ntype = custom/text\n' > "$REPO/kbar/polybar.ini"
mk_plugin "$REPO" kbind
printf 'super + k\n\tomakase plugin run kbind\n' > "$REPO/kbind/bindings.sxhkd"
eq "有 polybar.ini 就是 bar-widget" "bar-widget" "$(plugin_kinds kbar)"
eq "有 bindings.sxhkd 就是 bindings" "bindings" "$(plugin_kinds kbind)"
eq "menu_label 就是 menu" "menu" "$(plugin_kinds menup)"
eq "什么都没有就没有槽位" "" "$(plugin_kinds alpha)"
eq "三个槽位可同时存在" "bar-widget bindings menu" "$(plugin_kinds delta | tr '\n' ' ' | sed 's/ $//')"

# --- 身份与容错 --------------------------------------------------------------
mk_plugin "$REPO" noid
printf 'name=没有 id\nbin=impl\n' > "$REPO/noid/plugin.conf"
out="$(plugin_bad_dirs)"
has "id 缺失的目录被报出来" "$out" "noid"

mk_plugin "$REPO" badd
printf 'broken line without equals\n' > "$REPO/badd/defaults.conf"
out="$(plugin_validate badd)" && bad "defaults.conf 格式错应被拒绝" || has "defaults 格式错被指出" "$out" "key=value"

echo "配置重复声明"
dupdir="$TEST_BASE/dup"
mkdir -p "$dupdir/a" "$dupdir/b"
printf 'k=1\n' > "$dupdir/a/defaults.conf"
printf 'k=2\n' > "$dupdir/b/defaults.conf"
has "重复 key 被检出" "$(OMAKASE_PLUGIN_REPO_DIR="$dupdir" bash -c 'source "$1/lib/core/import.sh"; import config; omakase_conf_duplicate_keys' _ "$OMAKASE_HOME" 2>/dev/null)" "k"

# 非插件片段也要给空标签并返回 0（set -e 下调用方不能被沙死）
eval "$(sed -n "/^plugin_label_for_file()/,/^}/p" "$OMAKASE_HOME/settings/setting-keybindings.sh")"
label="$(plugin_label_for_file "$TEST_BASE/no-such-file.sxhkd" 2>/dev/null)"
eq "非插件片段标签为空" "" "$label"
check "非插件片段返回 0" plugin_label_for_file "$TEST_BASE/no-such-file.sxhkd"

# --- 状态 -------------------------------------------------------------------
eq "第一方且依赖齐 = bundled" "bundled" "$(plugin_state alpha)"
eq "第一方缺依赖 = blocked" "blocked" "$(plugin_state beta)"
eq "被覆盖后不再是第一方" "disabled" "$(plugin_state barp)"
eq "任一依赖满足即可用" "bundled" "$(plugin_state anydep)"
eq "缺依赖时报出整组" "definitely_not_a_command" "$(plugin_missing_deps beta)"
eq "第三方未启用 = disabled" "disabled" "$(plugin_state gamma)"
eq "未知插件" "unknown" "$(plugin_state nope)"

plugin_write_enabled gamma
eq "第三方启用后 = enabled" "enabled" "$(plugin_state gamma)"
eq "第一方不因启用列表改状态" "bundled" "$(plugin_state alpha)"
plugin_write_enabled ""

# --- 校验 -------------------------------------------------------------------
check "正常插件通过校验" plugin_validate alpha

mk_plugin "$REPO" nobind
: > "$REPO/nobind/bindings.sxhkd"
eq "空的键位片段不算 bindings" "" "$(plugin_kinds nobind)"

mk_plugin "$REPO" nobar
printf '; 只有注释\n[bar/main]\n' > "$REPO/nobar/polybar.ini"
out="$(plugin_validate nobar)" && bad "polybar.ini 里没有模块应被拒绝" || has "缺模块段落被指出" "$out" "module"

mk_plugin "$REPO" omakase-evil
out="$(plugin_validate omakase-evil)" && bad "保留前缀应被拒绝" || has "保留前缀报出" "$out" "保留前缀"

mk_plugin "$REPO" linked
ln -s /etc/passwd "$REPO/linked/link.txt"
out="$(plugin_validate linked)" && bad "符号链接应被拒绝" || has "符号链接被拒绝" "$out" "符号链接"

# --- 第一方不可启停 ----------------------------------------------------------
out="$(plugin_enable alpha 2>&1)" && bad "第一方不该能被启用" || has "第一方拒绝启用" "$out" "第一方插件"
out="$(plugin_disable alpha 2>&1)" && bad "第一方不该能被停用" || has "第一方拒绝停用" "$out" "第一方插件"

# --- 生成物只含第三方 --------------------------------------------------------
plugin_enable gamma || bad "启用第三方失败"
has "启用写入列表" "$(cat "$PLUGINS_CONF")" "enabled=gamma"
has "生成物带标记" "$(head -n 1 "$PLUGINS_POLYBAR_OUT")" "generated by omakase"
lacks "第一方不进合并产物" "$(cat "$PLUGINS_POLYBAR_OUT")" "alpha"
lacks "第一方 bar 模块不进合并产物" "$(cat "$PLUGINS_POLYBAR_OUT")" "[module/barp]"

plugin_enable delta >/dev/null 2>&1
pb="$(cat "$PLUGINS_POLYBAR_OUT")"
sx="$(cat "$PLUGINS_SXHKD_OUT")"
has "polybar 注入第三方模块" "$pb" "[module/delta]"
has "polybar 段落标记" "$pb" "; omakase plugin: delta"
has "sxhkd 注入第三方键位" "$sx" "super + y"
has "sxhkd 段落标记" "$sx" "# omakase plugin: delta"
check "plugin_wired 认已装配" plugin_wired delta

plugin_disable delta >/dev/null
lacks "停用后模块消失" "$(cat "$PLUGINS_POLYBAR_OUT")" "[module/delta]"
if plugin_wired delta; then bad "停用后 wired 应变假"; else ok "停用后 wired 变假"; fi

# --- 事务性 ------------------------------------------------------------------
plugin_enable delta >/dev/null 2>&1
before="$(cat "$PLUGINS_POLYBAR_OUT")"
# 文件在但读不出来：槽位仍由存在性判定，渲染必须失败而不是当它没有模块
chmod 000 "$USER/delta/polybar.ini"
plugin_render >/dev/null 2>&1 && bad "读不到 polybar.ini 应失败" || ok "读不到 polybar.ini 时 render 失败"
eq "失败时旧生成物原样保留" "$before" "$(cat "$PLUGINS_POLYBAR_OUT")"
leftover="$(find "$(dirname "$PLUGINS_POLYBAR_OUT")" -name 'plugins.ini.new.*' -print -quit 2>/dev/null)"
eq "失败不留临时文件" "" "$leftover"
chmod 644 "$USER/delta/polybar.ini"

# --- 执行 -------------------------------------------------------------------
plugin_write_enabled gamma >/dev/null
eq "plugin_run 转发参数" "hello world" "$(plugin_run gamma hello world 2>&1)"

plugin_write_enabled "" >/dev/null
( plugin_run gamma >/dev/null 2>&1 ) && bad "未启用的第三方不该执行" || ok "未启用的第三方拒绝执行"
eq "第一方无依赖时随时可执行" "ok" "$(plugin_run alpha ok 2>&1)"
( plugin_run beta >/dev/null 2>&1 ) && bad "缺依赖时不该执行" || ok "缺依赖时拒绝执行"

# --- 别名与安装器接口 ---------------------------------------------------------
plugin_write_enabled "" >/dev/null
mk_plugin "$REPO" aliasplug 'alias=ap'
printf 'super + w\n\tomakase plugin run aliasplug\n' > "$REPO/aliasplug/bindings.sxhkd"
eq "alias 能反查到插件 id" "aliasplug" "$(plugin_for_alias ap)"
if plugin_for_alias no_such_alias >/dev/null 2>&1; then bad "未知别名不该命中"; else ok "未知别名不命中"; fi
eq "plugin paths 输出 id 与路径" "aliasplug" "$(plugin_paths_with_id bindings.sxhkd | grep aliasplug | cut -f1)"

# --- menu 收集 ---------------------------------------------------------------
plugin_write_enabled gamma >/dev/null
eq "第一方 menu 项常驻，第三方要启用" "fieldy menup" "$(plugin_menu_ids | tr '\n' ' ' | sed 's/ $//')"
plugin_enable delta >/dev/null 2>&1
eq "启用第三方后多一项" "delta fieldy menup" "$(plugin_menu_ids | tr '\n' ' ' | sed 's/ $//')"

finish
