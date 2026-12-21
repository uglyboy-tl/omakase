#!/usr/bin/env bash
# doctor/render.sh - 渲染声明 / 生成物 / 主题

import core/args core/path doctor/report

# 渲染声明里的产物路径（绝对）。安装器写卸载清单时用
artifacts_cli() {
  theme_render_targets > /dev/null || return 1
  local line out
  for line in "${_THEME_RENDER_TARGETS[@]}"; do
    IFS='|' read -r _ _ out _ _ <<< "$line"
    theme_output_path "$out"
    printf '%s\n' "$REPLY"
  done
}

doctor_render_conf() {
  local line app tmpl out _ flags dst missing=0
  _report_section '渲染声明（menu/render.conf + 各插件的 render.conf）'
  if ! theme_render_targets > /dev/null; then
    _bad "缺 $MENU_RENDER_CONF" "检查仓库是否完整（menu/render.conf 必须存在，重新 clone/切分支）"
    return 0
  fi
  for line in "${_THEME_RENDER_TARGETS[@]}"; do
    IFS='|' read -r app tmpl out _ flags <<< "$line"
    if [ ! -f "$tmpl" ]; then
      _bad "$(printf '%-10s 模板缺失：%s' "$app" "$tmpl")" "检查 render.conf 对应的模板目录里是否有这个文件（菜单模板可由用户模板同名覆盖）"
      missing=$((missing + 1))
      continue
    fi
    theme_output_path "$out"
    dst="$REPLY"
    if [ -f "$dst" ]; then
      _ok "$(printf '%-10s -> %s' "$app" "$(_shrink_path "$dst")")"
    elif [[ ",$flags," == *",always,"* ]] || command -v "$app" > /dev/null 2>&1; then
      _bad "$(printf '%-10s 未生成：%s' "$app" "$(_shrink_path "$dst")")" "omakase ui-theme <当前主题>"
    else
      _note "$(printf '%-10s 未安装，跳过' "$app")"
    fi
  done
  [ "$missing" -eq 0 ] || _detail "  → $missing 处模板缺失，相关主题渲染会失败"
}

doctor_artifacts() {
  local state_home="$THEME_STATE_DIR" sig current theme
  sig="$state_home/render.sig"
  _report_section 生成物
  theme="$(cat "$state_home/theme/current" 2> /dev/null || true)"
  if [ -z "$theme" ]; then
    _note '还没有当前主题（跑一次 `omakase ui-theme <主题>`）'
    return 0
  fi
  current=""
  if theme_render_signature "$theme"; then current="$REPLY"; fi
  if [ -z "$current" ]; then
    _bad "算不出渲染签名（模板缺失？检查 menu/templates 与插件模板目录）" "补全仓库模板（git submodule/checkout）后跑 omakase ui-theme <主题>"
  elif [ ! -f "$sig" ]; then
    _note '还没有渲染记录（跑一次 `omakase ui-theme <主题>` 会留下）'
  elif [ "$(cat "$sig" 2> /dev/null)" = "$current" ]; then
    _ok "生成物与当前模板一致"
  else
    _bad "生成物来自旧模板/旧版本" "omakase ui-theme $theme"
  fi
}

doctor_themes() {
  local -a names=()
  local menu_templates_dir="${MENU_RENDER_CONF%/*}/templates"
  mapfile -t names < <(theme_list)
  local repo_count user_count overrides name dir missing line suffix
  repo_count="$(find "$OMAKASE_THEMES_DIR" -mindepth 2 -maxdepth 2 -name colors.toml 2> /dev/null | wc -l || true)"
  user_count="$(find "$THEMES_USER_DIR" -mindepth 2 -maxdepth 2 -name colors.toml 2> /dev/null | wc -l || true)"
  overrides=0
  for name in "${names[@]}"; do
    # if 而不是 && 链：set -e 下末尾失败会中断整个 doctor
    if [ -d "$OMAKASE_THEMES_DIR/$name" ] && [ -d "$THEMES_USER_DIR/$name" ]; then
      overrides=$((overrides + 1))
    fi
  done
  _report_section "主题（${#names[@]} 个；仓库 $repo_count，用户 $user_count，同名覆盖 $overrides）"
  for name in "${names[@]}"; do
    theme_dir "$name" || continue
    case "$REPLY" in
      "$THEMES_USER_DIR"/*)
        if [ -f "$THEMES_USER_DIR/$name/preview.jpg" ]; then suffix=""; else suffix="（无 preview.jpg）"; fi
        printf -v line '  %-16s 用户%s' "$name" "$suffix"
        _detail "$line"
        ;;
      *)
        _detail "  $name"
        ;;
    esac
  done
  # 用户主题少写了键，模板里会留下字面 {{ 变量 }}、渲染直接失败，所以这里先点出来。
  # 参照只用「模板真的引用到的键」：mode 这类只给脚本看的字段不参与比较
  local -a ref_files=("$OMAKASE_THEMES_DIR"/*/colors.toml)
  [ -f "${ref_files[0]:-}" ] || {
    _note "仓库里没有调色板，跳过用户主题的缺键检查"
    return 0
  }
  local config_dir
  path.config_dir config_dir
  local -a ref_keys=()
  mapfile -t ref_keys < <(
    grep -rhoE '\{\{ [a-z0-9_]+ \}\}' "$menu_templates_dir" "$THEMES_USER_DIR/templates" \
      "$OMAKASE_HOME"/plugins/*/*.tpl "$OMAKASE_HOME"/plugins/*/templates \
      "$config_dir"/plugins/*/*.tpl "$config_dir"/plugins/*/templates 2> /dev/null |
      sed 's/[{} ]//g' | sort -u
  )
  local key keys=""
  while IFS= read -r key; do
    for name in "${ref_keys[@]}"; do
      if [ "$key" = "$name" ]; then
        keys="${keys:+$keys }$key"
        break
      fi
    done
  done < <(grep -hoE '^[[:space:]]*[a-z_]+[[:space:]]*=' "${ref_files[@]}" | tr -d ' =' | sort -u)
  [ -n "$keys" ] || {
    _note "模板里没引用任何颜色键，跳过缺键检查"
    return 0
  }
  for name in "${names[@]}"; do
    theme_dir "$name" || continue
    dir="$REPLY"
    case "$dir" in "$THEMES_USER_DIR"/*) ;; *) continue ;; esac
    missing="$(comm -23 <(printf '%s\n' "$keys" | tr ' ' '\n' | sort -u) \
      <(grep -oE '^[[:space:]]*[a-z_]+[[:space:]]*=' "$dir/colors.toml" 2> /dev/null | tr -d ' =' | sort -u) | paste -sd' ')"
    [ -z "$missing" ] || _bad "用户主题 $name 缺键：$missing" "在 ${THEMES_USER_DIR}/$name/colors.toml 补上这些键，或删掉该用户主题用仓库版"
  done
  return 0
}
