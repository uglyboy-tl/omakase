#!/usr/bin/env bash
# doctor/artifacts.sh - 产物路径查询（安装器写卸载清单时用）

import core/args theme/engine

artifacts_cli() {
  theme_render_targets > /dev/null || return 1
  local line out
  for line in "${_THEME_RENDER_TARGETS[@]}"; do
    IFS='|' read -r _ _ out _ _ <<< "$line"
    theme_output_path "$out"
    printf '%s\n' "$REPLY"
  done
}
