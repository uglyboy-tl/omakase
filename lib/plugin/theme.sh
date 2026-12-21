#!/usr/bin/env bash
# plugin/theme.sh - active 插件的主题渲染输入：render.conf 目标 + 模板/声明内容校验和（给 ui-theme/doctor）

import plugin/registry

# 主题渲染输入：active 插件的 render.conf 目标 + 模板/声明内容校验和（给 ui-theme 消费）
plugin_theme_manifest() {
  local dir app tmpl out reload flags digest cksum_out target
  local -a dirs=() files=() targets=()
  plugin_active_dirs > /dev/null || return 1
  dirs=("${PLUGIN_ACTIVE_DIRS[@]}")
  for dir in "${dirs[@]}"; do
    [ -f "$dir/render.conf" ] || continue
    files+=("$dir/render.conf")
    while IFS='|' read -r app tmpl out reload flags; do
      case "$app" in '' | '#'*) continue ;; esac
      [ -n "$tmpl" ] && [ -n "$out" ] || continue
      case "$tmpl" in
        /* | .. | ../* | */.. | */../*)
          printf '插件 %s 的 render.conf 模板必须是插件目录内的相对路径：%s\n' "${dir##*/}" "$tmpl" >&2
          return 1
          ;;
      esac
      tmpl="$dir/$tmpl"
      if [ -f "$tmpl" ]; then files+=("$tmpl"); fi
      targets+=("$app|$tmpl|$out|$reload|$flags")
    done < "$dir/render.conf"
  done
  if [ "${#files[@]}" -gt 0 ]; then
    cksum_out="$({
      printf '%s\n' "${files[@]}"
      cat "${files[@]}"
    } | cksum)"
  else
    cksum_out="$(cksum < /dev/null)"
  fi
  digest="${cksum_out%% *}"
  printf 'digest\t%s\n' "$digest"
  for target in "${targets[@]}"; do
    printf 'target\t%s\n' "$target"
  done
}

plugin_theme_cli() {
  args.init "主题渲染输入：digest 行 + active 插件的 render.conf 目标"
  args.process "$@"
  plugin_theme_manifest
}
