#!/usr/bin/env bash
# doctor/wiring.sh - 生成物接线：应用引用、polybar 配置、sxhkd 标签

import doctor/report

_polybar_include_value() { # <行>：解析 include-file 的值（去行内注释与首尾空白）
  local line="$1" val
  [[ $line =~ ^[[:space:]]*include-file[[:space:]]*=(.*)$ ]] || return 1
  val="${BASH_REMATCH[1]}"
  val="${val%%;*}"
  val="${val#"${val%%[![:space:]]*}"}"
  val="${val%"${val##*[![:space:]]}"}"
  [ -n "$val" ] || return 1
  printf '%s\n' "$val"
}

_polybar_resolve_include() { # <引用者文件> <include 值>
  local src="$1" raw="$2"
  case "$raw" in
    '$HOME/'*) printf '%s/%s\n' "$HOME" "${raw#\$HOME/}" ;;
    \~/*) printf '%s/%s\n' "$HOME" "${raw#\~/}" ;;
    /*) printf '%s\n' "$raw" ;;
    *) printf '%s/%s\n' "${src%/*}" "$raw" ;;
  esac
}

# 递归展开 include-file，输出去重后的文件列表
_polybar_collect_files() { # <根文件...>
  local -a queue=("$@")
  local -A seen=()
  local i=0 f line raw target key
  while [ "$i" -lt "${#queue[@]}" ]; do
    f="${queue[$i]}"
    i=$((i + 1))
    [ -f "$f" ] || continue
    key="$(readlink -f "$f" 2> /dev/null || printf '%s' "$f")"
    [ -n "${seen[$key]:-}" ] && continue
    seen["$key"]=1
    printf '%s\n' "$f"
    while IFS= read -r line; do
      raw="$(_polybar_include_value "$line")" || continue
      target="$(_polybar_resolve_include "$f" "$raw")"
      if [ -f "$target" ]; then
        queue+=("$target")
      fi
    done < "$f"
  done
}

# 被 modules-left/center/right 引用但没有 [module/NAME] 定义的名字，一行一个
_polybar_missing_modules() { # <文件...>
  local f line rest mod
  local -A defined=() used=()
  for f in "$@"; do
    [ -f "$f" ] || continue
    while IFS= read -r line; do
      if [[ $line =~ ^[[:space:]]*\[module/([^]]+)\] ]]; then
        defined["${BASH_REMATCH[1]}"]=1
      elif [[ $line =~ ^[[:space:]]*modules-(left|center|right)[[:space:]]*=(.*)$ ]]; then
        rest="${BASH_REMATCH[2]%%;*}"
        rest="${rest//,/ }"
        for mod in $rest; do
          if [ -n "$mod" ]; then
            used["$mod"]=1
          fi
        done
      fi
    done < "$f"
  done
  for mod in "${!used[@]}"; do
    [ -n "${defined[$mod]:-}" ] || printf '%s\n' "$mod"
  done | sort -u
}

_wire() {
  local name="$1" needle="$2" hint="${3:-}"
  shift 3
  local f first="" found=""
  for f in "$@"; do
    [ -f "$f" ] || continue
    [ -n "$first" ] || first="$f"
    if grep -qF -- "$needle" "$f" 2> /dev/null; then
      found="$f"
      break
    fi
  done
  if [ -n "$found" ]; then
    _ok "$name：$(_shrink_path "$found") 已引用"
  elif [ -n "$first" ]; then
    _bad "$name：$(_shrink_path "$first") 等 $# 个文件里都没引用到 \`$needle\`" "${hint:-在配置里引用 $needle}"
  else
    _bad "$name：没有文件可查${hint:+（$hint）}" "确认 $name 已安装，并在配置里引用 $needle"
  fi
}

doctor_wiring() {
  local cfg="${XDG_CONFIG_HOME:-$HOME/.config}" f app needle hint files
  _report_section 生成物接线

  if [ -f "$cfg/rofi/omakase-base.rasi" ]; then
    _ok "rofi omakase-base.rasi 已生成"
  else
    _bad "rofi omakase-base.rasi 缺失，否则 ui-menu/ui-keys 起不来" "omakase ui-theme <主题>"
  fi

  # 应用|产物里的关键字符串|没引用时的提示|要查的文件（空格分隔，可含 glob）
  local -a wires=(
    "polybar|colors.ini|colors.ini 缺失时 polybar 启动失败|$cfg/polybar/*.ini"
    "polybar 模块|plugins/polybar.ini|在自己的 polybar 配置里 include-file 指向它|$cfg/polybar/*.ini"
    "alacritty|colors.toml|需在 [general] import 里引入|$cfg/alacritty/alacritty.toml"
    "ghostty|colors.conf|需 config-file/theme 指向 colors.conf|$cfg/ghostty/config*"
    "bspwm|colors.sh|需 source ~/.config/bspwm/colors.sh|$cfg/bspwm/bspwmrc"
    "zathura|colors.conf|需 include colors.conf|$cfg/zathura/zathurarc"
    "fcitx5|Theme=omakase|需一次性设 Theme=omakase|$cfg/fcitx5/conf/classicui.conf"
    "urxvt|Xresources.d|需 cpp #include 引 Xresources.d/*|$cfg/X11/Xresources $HOME/.Xresources"
    "btop|color_theme = \"omakase\"|btop 要一次性设 color_theme = \"omakase\"|$cfg/btop/btop.conf"
  )
  local w
  for w in "${wires[@]}"; do
    IFS='|' read -r app needle hint files <<< "$w"
    command -v "${app%% *}" > /dev/null 2>&1 || continue
    # shellcheck disable=SC2086  # files 是空格分隔的文件列表
    _wire "$app" "$needle" "$hint" $files
  done

  # 模块硬依赖 font-2 / font-3 / font-5 三个槽位（format-font / label-font），缺了图标是空白
  local -a pbfiles=("$cfg"/polybar/*.ini "$cfg"/polybar/*/*.ini)
  if command -v polybar > /dev/null 2>&1 && [ -f "${pbfiles[0]}" ]; then
    local slot missing=()
    for slot in 2 3 5; do
      grep -qE "^[[:space:]]*font-${slot}[[:space:]]*=" "${pbfiles[@]}" 2> /dev/null || missing+=("font-$slot")
    done
    if [ "${#missing[@]}" -eq 0 ]; then
      _ok "polybar 字体槽 font-2/3/5 齐全"
    else
      _bad "polybar 配置缺字体槽：${missing[*]}（模块的 format-font/label-font 指向它们，缺了图标会空白）" "在 polybar 配置里补 font-2/font-3/font-5，或从 dotfiles 恢复"
    fi

    # include-file 目标不存在时 polybar 直接起不来，比图标空白更严重
    local src line raw target bad_inc=0
    local -a roots=()
    for src in "${pbfiles[@]}"; do
      if [ -f "$src" ]; then
        roots+=("$src")
      fi
    done
    for src in "${roots[@]}"; do
      while IFS= read -r line; do
        raw="$(_polybar_include_value "$line")" || continue
        target="$(_polybar_resolve_include "$src" "$raw")"
        [ -f "$target" ] && continue
        _bad "polybar include 目标缺失：$raw（$(_shrink_path "$target")）" "修 include-file 路径或创建目标文件（仓库不在默认位置时改 plugins/polybar.ini）"
        bad_inc=1
      done < "$src"
    done
    [ "$bad_inc" = 1 ] || _ok "polybar include 目标都存在"

    local -a pbfiles_all=() miss_mods=()
    mapfile -t pbfiles_all < <(_polybar_collect_files "${roots[@]}")
    mapfile -t miss_mods < <(_polybar_missing_modules "${pbfiles_all[@]}")
    if [ "${#miss_mods[@]}" -eq 0 ]; then
      _ok "polybar modules-left/center/right 引用的模块都有定义"
    else
      _bad "polybar 引用了未定义的模块：${miss_mods[*]}" "补上 [module/<名字>] 定义，或从 modules-left/center/right 移除这些名字"
    fi
  fi

  for f in "$cfg/gtk-3.0/gtk.css" "$cfg/gtk-4.0/gtk.css"; do
    if [ -f "$f" ]; then
      _ok "$(_shrink_path "$f")（整文件接管，勿手改）"
    fi
  done

  if command -v dunst > /dev/null 2>&1; then
    if [ -f "$cfg/dunst/dunstrc.d/colors.conf" ]; then
      _ok "dunst：dunstrc.d/colors.conf 已生成"
    else
      _bad "dunst：dunstrc.d/colors.conf 不存在" "omakase ui-theme <主题> 重新渲染生成物"
    fi
  fi

  local -a confs=()
  mapfile -t confs < <(sxhkd_conf_files)
  if [ "${#confs[@]}" -eq 0 ]; then
    _bad "sxhkd：$(_shrink_path "$SXHKD_CONF_DIR") 下没有任何配置" "摆一份 sxhkdrc 到 $SXHKD_CONF_DIR，或运行 omakase-setup 装默认配置"
  else
    _ok "sxhkd：加载 ${#confs[@]} 个配置"
    for f in "${confs[@]}"; do _detail "      $(_shrink_path "$f")"; done
    # 框架标签指向的键位已经不在任何 sxhkd 配置里：菜单会列出按了没反应的快捷键
    # sxhkd 支持花括号展开（XF86Audio{RaiseVolume,LowerVolume}），必须用展开后的键位比
    local parsed="" key
    parsed="$("$KEYS_CMD" "${confs[@]}" 2> /dev/null)" || parsed=""
    if [ -z "$parsed" ]; then
      _note "解析不出 sxhkd 键位（缺 python3 或脚本报错），跳过标签检查"
    else
      local -A seen=()
      while IFS=$'\t' read -r _ key _; do
        if [ -n "$key" ]; then
          seen["$key"]=1
        fi
      done <<< "$parsed"
      local -a stale=()
      for key in "${!KEYS_LABEL[@]}"; do
        [ -n "${seen[$key]:-}" ] || stale+=("$key")
      done
      # 只是菜单里会多出按了没反应的条目，不影响功能，所以给提示级
      [ "${#stale[@]}" -eq 0 ] || _note "KEYS_LABEL 里这些键位已不在 sxhkd 配置中（菜单会多出无效项）：$(printf '%s\n' "${stale[@]}" | sort | tr '\n' ' ' | sed 's/ $//')"
    fi
  fi
}
