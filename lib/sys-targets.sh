#!/usr/bin/env bash
# sys-targets.sh - 渲染目标清单（安装器写安装清单用）

import render ui-theme

targets_cli() {
  while IFS='|' read -r _app _tmpl out _rest; do
    [ -n "$out" ] || continue
    printf '%s\n' "$(render_dest "$out")"
  done < <(render_targets)
}
