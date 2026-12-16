#!/usr/bin/env bash
# menu-doctor.sh - 体检页：运行 `omakase doctor`，把最终诊断结果交给只读查看器

set -euo pipefail
source "${BASH_SOURCE[0]%/*}/ui.sh"
source "${BASH_SOURCE[0]%/*}/viewer.sh"
page_boot "体检页：运行 omakase doctor 并查看结果" "$@"

out="$(mktemp)"
trap 'rm -f "$out"' EXIT
rc=0
run_with_loading "正在体检，请稍候…" "$out" omakase doctor || rc=$?
if [ ! -s "$out" ]; then
  printf '体检没有输出（rc=%s）\n' "$rc" >&2
  exit 1
fi
if [ "$rc" = 0 ]; then
  show_file "$out" "体检（通过）"
else
  show_file "$out" "体检（有问题，看修复建议）"
fi
