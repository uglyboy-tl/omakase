#!/usr/bin/env bash
# 插件引擎：发现/覆盖、第一方与第三方分流、校验、生成物、dispatch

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

mk_plugin() {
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
cat > "$REPO/fieldy/plugin.conf" << 'EOF'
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
source "$OMAKASE_HOME/lib/plugin.sh"
import plugin/query.sh plugin/validate doctor/plugin
# 壳不再无条件加载子模块，测试要全套函数就显式 import
import plugin/run.sh plugin/manage.sh plugin/toggle.sh plugin/alias
export OMAKASE_DRY_RUN=1

# 新接口下的取值辅助：plugin_find 写全局，函数内读出来
field_of() {
  plugin_find "$1" > /dev/null || return 1
  plugin_field "${2:-name}"
  printf '%s' "$_PLUGIN_FIELD"
}
state_of() {
  plugin_find "$1" > /dev/null || {
    printf 'unknown'
    return 0
  }
  plugin_state "$_PLUGIN_ID" "$_PLUGIN_FIRST_PARTY"
  printf '%s' "$_PLUGIN_STATE"
}
kinds_of() {
  plugin_find "$1" > /dev/null || return 1
  local k=""
  [ -f "$_PLUGIN_DIR/polybar.ini" ] && k+="bar-widget "
  [ -s "$_PLUGIN_DIR/bindings.sxhkd" ] && k+="bindings "
  [ -x "$_PLUGIN_DIR/toggle" ] && k+="toggle "
  plugin_field menu_label
  [ -n "$_PLUGIN_FIELD" ] && k+="menu "
  printf '%s' "${k% }"
}

echo "发现：用户目录优先，id 与目录名无关"
scan="$(plugin_scan_dirs)"
eq "发现全部插件" "alpha anydep barp beta delta fieldy gamma menup oddname shared" \
  "$(printf '%s\n' "$scan" | cut -f1 | sort | tr '\n' ' ' | sed 's/ $//')"
col() { printf '%s\n' "$scan" | awk -F'\t' -v id="$1" -v n="$2" '$1 == id { print $n }'; }
eq "同名时用户目录优先" "$USER/shared" "$(col shared 2)"
eq "被覆盖的算第三方" "0" "$(col shared 3)"
eq "目录名与 id 不同也按 id 发现" "$USER/renamed-dir" "$(col oddname 2)"
eq "目录改名后仍能按 id 覆盖第一方" "$USER/other-dir" "$(col barp 2)"
eq "字段跟 id 走" "目录名无关" "$(field_of oddname)"

echo "第一方判定：仓库里有这个 id 就算，用户覆盖版也算"
plugin_find alpha > /dev/null
plugin_is_first_party alpha "$_PLUGIN_FIRST_PARTY" || bad "alpha 应是第一方"
plugin_find gamma > /dev/null
if plugin_is_first_party gamma "$_PLUGIN_FIRST_PARTY"; then bad "第三方不该算第一方"; else ok "第三方判定"; fi
plugin_find shared > /dev/null
plugin_is_first_party shared "$_PLUGIN_FIRST_PARTY" || bad "shared 覆盖了仓库版，应算第一方"
eq "读取字段（保留内部空格）" "字段  测试" "$(field_of fieldy)"

echo "状态四态"
eq "第一方且依赖齐 = bundled" "bundled" "$(state_of alpha)"
eq "第一方缺依赖 = blocked" "blocked" "$(state_of beta)"
eq "被覆盖后仍是第一方 = bundled" "bundled" "$(state_of barp)"
eq "任一依赖满足即可用" "bundled" "$(state_of anydep)"
eq "第三方未启用 = disabled" "disabled" "$(state_of gamma)"
eq "未知插件" "unknown" "$(state_of nope)"
plugin_find beta > /dev/null
plugin_field requires
plugin_deps_missing "$_PLUGIN_FIELD"
eq "缺依赖时报出整组" "definitely_not_a_command" "$_PLUGIN_MISSING"

echo "槽位由目录内容推断"
mk_plugin "$REPO" kbar
printf '[module/kbar]\ntype = custom/text\n' > "$REPO/kbar/polybar.ini"
mk_plugin "$REPO" nobind
: > "$REPO/nobind/bindings.sxhkd"
eq "有 polybar.ini 就是 bar-widget" "bar-widget" "$(kinds_of kbar)"
eq "三个槽位可同时存在" "bar-widget bindings menu" "$(kinds_of delta)"
eq "什么都没有就没有槽位" "" "$(kinds_of alpha)"
eq "空的键位片段不算 bindings" "" "$(kinds_of nobind)"

echo "覆盖第一方有记录"
plugin_find shared > /dev/null
plugin_bundled shared || bad "shared 盖住了仓库同名，plugin_bundled 应认出来"
plugin_find gamma > /dev/null
plugin_bundled gamma && bad "第三方不该算仓库里有" || ok "第三方不在仓库"

mk_plugin "$REPO" noid
printf 'name=没有 id\nbin=impl\n' > "$REPO/noid/plugin.conf"
out="$(doctor_plugin_bad_dirs)"
has "id 缺失的目录被报出来" "$out" "noid"

mk_plugin "$REPO" badd
printf 'broken line without equals\n' > "$REPO/badd/defaults.conf"
out="$(plugin_validate badd)" && bad "defaults.conf 格式错应被拒绝" || has "defaults 格式错被指出" "$out" "key=value"

check "正常插件通过校验" plugin_validate alpha

mk_plugin "$REPO" nobar
printf '; 只有注释\n[bar/main]\n' > "$REPO/nobar/polybar.ini"
out="$(plugin_validate nobar)" && bad "polybar.ini 里没有模块应被拒绝" || has "缺模块段落被指出" "$out" "module"

mk_plugin "$REPO" omakase-evil
out="$(plugin_validate omakase-evil)" && bad "保留前缀应被拒绝" || has "保留前缀报出" "$out" "保留前缀"

mk_plugin "$REPO" linked
ln -s /etc/passwd "$REPO/linked/link.txt"
out="$(plugin_validate linked)" && bad "符号链接应被拒绝" || has "符号链接被拒绝" "$out" "符号链接"

out="$(plugin_enable alpha 2>&1)" && bad "第一方不该能被启用" || has "第一方拒绝启用" "$out" "第一方插件"
out="$(plugin_disable alpha 2>&1)" && bad "第一方不该能被停用" || has "第一方拒绝停用" "$out" "第一方插件"

plugin_enable gamma || bad "启用第三方失败"
has "启用写入列表" "$(cat "$PLUGINS_CONF")" "enabled=gamma"
has "生成物带标记" "$(head -n 1 "$PLUGINS_POLYBAR_OUT")" "generated by omakase"
lacks "第一方不进合并产物" "$(cat "$PLUGINS_POLYBAR_OUT")" "alpha"
lacks "第一方 bar 模块不进合并产物" "$(cat "$PLUGINS_POLYBAR_OUT")" "[module/barp]"

plugin_enable delta > /dev/null 2>&1
pb="$(cat "$PLUGINS_POLYBAR_OUT")"
sx="$(cat "$PLUGINS_SXHKD_OUT")"
has "polybar 注入第三方模块" "$pb" "[module/delta]"
has "polybar 段落标记" "$pb" "; omakase plugin: delta"
has "sxhkd 注入第三方键位" "$sx" "super + y"
has "sxhkd 段落标记" "$sx" "# omakase plugin: delta"
doctor_plugin_wired delta || bad "wired 认已装配"

plugin_disable delta > /dev/null
lacks "停用后模块消失" "$(cat "$PLUGINS_POLYBAR_OUT")" "[module/delta]"
if doctor_plugin_wired delta; then bad "停用后 wired 应变假"; else ok "停用后 wired 变假"; fi

plugin_enable delta > /dev/null 2>&1
before="$(cat "$PLUGINS_POLYBAR_OUT")"
# 文件在但读不出来：渲染必须失败而不是当它没有模块
chmod 000 "$USER/delta/polybar.ini"
plugin_render > /dev/null 2>&1 && bad "读不到 polybar.ini 应失败" || ok "读不到 polybar.ini 时 render 失败"
eq "失败时旧生成物原样保留" "$before" "$(cat "$PLUGINS_POLYBAR_OUT")"
leftover="$(find "$(dirname "$PLUGINS_POLYBAR_OUT")" -name 'plugins.ini.new.*' -print -quit 2> /dev/null)"
eq "失败不留临时文件" "" "$leftover"
chmod 644 "$USER/delta/polybar.ini"

_manage_write_enabled gamma > /dev/null
eq "plugin_run 转发参数" "hello world" "$(plugin_run_cli gamma hello world 2>&1)"

_manage_write_enabled "" > /dev/null
(plugin_run_cli gamma > /dev/null 2>&1) && bad "未启用的第三方不该执行" || ok "未启用的第三方拒绝执行"
eq "第一方无依赖时随时可执行" "ok" "$(plugin_run_cli alpha ok 2>&1)"
(plugin_run_cli beta > /dev/null 2>&1) && bad "缺依赖时不该执行" || ok "缺依赖时拒绝执行"

_manage_write_enabled "" > /dev/null
mk_plugin "$REPO" aliasplug 'alias=ap'
printf 'super + w\n\tomakase plugin run aliasplug\n' > "$REPO/aliasplug/bindings.sxhkd"
eq "alias 能反查到插件 id" "aliasplug" "$(plugin_alias_owner ap)"
if plugin_alias_owner no_such_alias > /dev/null 2>&1; then bad "未知别名不该命中"; else ok "未知别名不命中"; fi
eq "plugin paths 输出 id 与路径" "aliasplug" "$(plugin_paths_cli bindings.sxhkd | grep aliasplug | cut -f1)"

echo "alias 接管与独立命令"
mk_plugin "$USER" notifyplug 'alias=notify volume'
eq "plugin_alias_owner 找到声明者" "notifyplug" "$(plugin_alias_owner notify)"
eq "同一插件可声明多个 alias" "notifyplug" "$(plugin_alias_owner volume)"
if plugin_alias_owner menu > /dev/null 2>&1; then bad "没声明 menu 的插件不该被找到"; else ok "未声明的命令不被接管"; fi
if plugin_alias_owner brightness > /dev/null 2>&1; then bad "brightness 没声明"; else ok "另一个 api 命令不被接管"; fi
_manage_write_enabled notifyplug > /dev/null
eq "接管后交给插件执行" "hello" "$(plugin_alias_exec notify hello 2>&1)"
_manage_write_enabled "" > /dev/null
# 插件失败时 plugin_alias_exec 会 exit（不回退内置），所以放进子 shell 验返回值
(plugin_alias_exec notify hello > /dev/null 2>&1) && bad "未启用不该接管" || ok "未启用的插件不接管"
if (plugin_alias_exec notify hello > /dev/null 2>&1); then
  bad "未启用时应返回非 0，不该回退内置"
else
  ok "未启用时返回非 0（不回退内置）"
fi

echo "alias 解析不依赖字段顺序"
mk_plugin "$USER" orderplug
printf 'alias=order cmd\nid=orderplug\nbin=impl\n' > "$USER/orderplug/plugin.conf"
eq "alias 在 id 之前也能找到" "orderplug" "$(plugin_alias_owner order)"
eq "同一文件里的第二个 alias 也认" "orderplug" "$(plugin_alias_owner cmd)"

_manage_write_enabled gamma > /dev/null
eq "第一方 menu 项常驻，第三方要启用" "fieldy menup" "$(plugin_menu_cli | cut -f1 | tr '\n' ' ' | sed 's/ $//')"
plugin_enable delta > /dev/null 2>&1
eq "启用第三方后多一项" "delta fieldy menup" "$(plugin_menu_cli | cut -f1 | tr '\n' ' ' | sed 's/ $//')"

finish
