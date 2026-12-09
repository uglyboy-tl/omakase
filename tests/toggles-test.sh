#!/usr/bin/env bash
# tests/toggles-test.sh - 开关引擎：requires 过滤、失败不写状态、settle 静默

set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

isolate

# 造三个开关：依赖齐全的、缺依赖的、应用必失败的
export TOGGLES_DIR="$TEST_BASE/toggles"
mkdir -p "$TOGGLES_DIR"

cat > "$TOGGLES_DIR/plain.sh" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  label) printf 'Plain\n' ;;
  default) printf '0\n' ;;
  apply) exit 0 ;;
esac
EOF

cat > "$TOGGLES_DIR/ghost.sh" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  requires) printf 'definitely_not_a_command\n' ;;
  label) printf 'Ghost\n' ;;
  apply) exit 0 ;;
esac
EOF

cat > "$TOGGLES_DIR/broken.sh" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  label) printf 'Broken\n' ;;
  apply) printf 'boom\n' >&2; exit 1 ;;
esac
EOF

chmod +x "$TOGGLES_DIR"/*.sh
source "$OMAKASE_HOME/lib/core/import.sh"
source "$OMAKASE_HOME/lib/toggles.sh"

echo "requires 过滤"
eq "全部开关 3 个" "3" "$(toggles_all_keys | wc -l)"
visible="$(toggles_keys)"
lacks "缺依赖的开关不出现在可见列表" "$visible" "ghost"
has "依赖齐全的开关可见" "$visible" "plain"
menu_lines="$(toggles_lines)"
lacks "缺依赖的开关不出现在菜单行" "$menu_lines" "Ghost"

echo "应用失败不落状态"
if toggle_set broken 1 >/dev/null 2>&1; then
  bad "应用失败时应返回非 0"
else
  ok "应用失败时返回非 0"
fi
check "应用失败时没有写状态" test ! -f "$TOGGLE_STATE_DIR/broken"

echo "settle 模式静默且落状态"
if toggle_set broken 1 settle >/dev/null 2>&1; then ok "settle 忽略失败"; else bad "settle 应忽略失败"; fi
check "settle 仍然写状态" test -f "$TOGGLE_STATE_DIR/broken"

echo "切换失败要报出来（不能报成「已关闭」）"
setup_fail="$TEST_BASE/failtoggles"
mkdir -p "$setup_fail"
cat > "$setup_fail/boom.sh" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  label) printf 'Boom\n' ;;
  apply) printf 'kaboom\n' >&2; exit 1 ;;
esac
EOF
chmod +x "$setup_fail/boom.sh"
out="$(TOGGLES_DIR="$setup_fail" bash -c '
  source "$1/tests/lib.sh" >/dev/null 2>&1
  source "$1/lib/toggles.sh"
  exit_code=0
  new="$(toggle_flip boom)" || exit_code=$?
  printf "code=%s new=%s\n" "$exit_code" "$new"
' _ "$OMAKASE_HOME" 2>&1)"
has "失败时 toggle_flip 返回非 0" "$out" "code=1"
has "失败时不产生新状态" "$out" "new="

echo "正常翻转"
eq "默认状态 0" "0" "$(toggle_state plain)"
eq "翻转后为 1" "1" "$(toggle_flip plain)"
eq "再翻转回 0" "0" "$(toggle_flip plain)"

finish
