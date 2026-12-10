#!/usr/bin/env bash
# doctor.sh - 体检：`omakase doctor`（依赖清单是它的 `deps` 子命令）
#   omakase doctor deps          依赖清单：一行一包 <包名>\t<分节>\t<present|missing>
#
# 内容会拉进 render / 开关 / 壁纸 / OSD 一整串，所以不挂在 omakase 每次启动的路径上。

# import.sh 自己有重入保护：同进程里已加载就直接返回，子进程里重新装
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/core/import.sh"

import core/args render ui-theme sys-sxhkd ui-toggle plugin/run ui-wallpaper api/notify

_shrink_path() { printf '%s' "${1/#$HOME/~}"; }

# "<分节>\t<包名>\t<检查方式>\t<说明>"；检查方式为 cmd:<命令> 或 py:<模块>，默认同包名
_deps_entries() {
  local deps_file="$OMAKASE_HOME/deps.txt" line section="" pkg comment check
  [ -f "$deps_file" ] || return 0
  while IFS= read -r line; do
    case "$line" in
      '# ===== '*)
        section="${line#\# ===== }"
        section="${section%% =====*}"
        continue
        ;;
      '' | '#'*) continue ;;
    esac
    pkg="${line%%[[:space:]]*}"
    comment="${line:${#pkg}}"
    check="$pkg"
    if [[ "$comment" =~ \[cmd:[[:space:]]*([^]]+)\] ]]; then
      check="cmd:${BASH_REMATCH[1]}"
    elif [[ "$comment" =~ \[py:[[:space:]]*([^]]+)\] ]]; then
      check="py:${BASH_REMATCH[1]}"
    fi
    comment="$(printf '%s' "$comment" | sed 's/\[cmd:[^]]*\]//; s/\[py:[^]]*\]//; s/^[[:space:]]*#[[:space:]]*//; s/[[:space:]]*$//')"
    printf '%s\t%s\t%s\t%s\n' "$section" "$pkg" "$check" "$comment"
  done < "$deps_file"
}

_dep_present() { # <包名|cmd:命令[|命令...]|py:模块>
  local spec candidate
  case "$1" in
    cmd:*)
      spec="${1#cmd:}"
      for candidate in ${spec//|/ }; do
        command -v "$candidate" > /dev/null 2>&1 && return 0
      done
      return 1
      ;;
    py:*)
      spec="${1#py:}"
      # deps.txt 里的模块名写坏时，报"缺包"而不是让 python 抛语法错
      case "$spec" in '' | *[!A-Za-z0-9_.]*) return 1 ;; esac
      python3 -c "import $spec" > /dev/null 2>&1
      ;;
    *) command -v "$1" > /dev/null 2>&1 ;;
  esac
}

doctor_deps() {
  local ok="✓" no="✗" section pkg check desc cur=""
  local -A titles=(
    [core]='依赖 - 核心（缺了核心功能不可用）'
    [feature]='依赖 - 功能（缺了对应功能自动消失）'
    [theme]='依赖 - 主题目标（装了才渲染，没装自动跳过）'
    [install]='依赖 - 安装期（运行时不需要）'
  )
  while IFS=$'\t' read -r section pkg check desc; do
    [ -n "$section" ] || continue
    if [ "$section" != "$cur" ]; then
      printf '\n%s\n' "${titles[$section]:-$section}"
      cur="$section"
    fi
    if _dep_present "$check"; then
      printf '  %s %s\n' "$ok" "$pkg"
    else
      case "$section" in
        core) printf '  %s %s（缺）：%s\n' "$no" "$pkg" "$desc" ;;
        theme) printf '  - %s（未装，主题会跳过它）\n' "$pkg" ;;
        *) printf '  - %s（未装）：%s\n' "$pkg" "$desc" ;;
      esac
    fi
  done < <(_deps_entries)
}

# 渲染声明里的产物路径（绝对）。安装器写卸载清单时用
artifacts_cli() {
  while IFS='|' read -r _app _tmpl out _rest; do
    [ -n "$out" ] || continue
    printf '%s\n' "$(render_dest "$out")"
  done < <(render_targets)
}

# 退出码只看 core：只有 core 有缺失才算 1（theme 那种「装了才渲染」的缺失是常态）
deps_cli() {
  args.init "列出 deps.txt 里的每个依赖及其是否就位"
  args.add_options "missing" "m" "只列缺失的"
  args.add_options "EXAMPLE" "--missing | cut -f1" "把缺的包名直接交给包管理器"
  args.process "$@"
  local only_missing=0 section pkg check desc rc=0
  args.has "-m" "--missing" && only_missing=1
  while IFS=$'\t' read -r section pkg check desc; do
    [ -n "$section" ] || continue
    if _dep_present "$check"; then
      [ "$only_missing" = 1 ] && continue
      printf '%s\t%s\tpresent\n' "$pkg" "$section"
    else
      printf '%s\t%s\tmissing\n' "$pkg" "$section"
      [ "$section" = core ] && rc=1
    fi
  done < <(_deps_entries)
  return "$rc"
}

doctor_render_conf() {
  local app tmpl out _ flags dst missing=0
  printf '\n渲染声明（themes/render.conf + 各插件的 render.conf）\n'
  if ! render_targets > /dev/null; then
    printf '  ✗ 缺 %s\n' "$RENDER_CONF_FILE"
    return 0
  fi
  while IFS='|' read -r app tmpl out _ flags; do
    [ -n "$app" ] || continue
    if ! render_template_path "$tmpl" > /dev/null; then
      printf '  ✗ %-10s 模板缺失：%s\n' "$app" "$tmpl"
      missing=$((missing + 1))
      continue
    fi
    dst="$(render_dest "$out")"
    if [ -f "$dst" ]; then
      printf '  ✓ %-10s -> %s\n' "$app" "$(_shrink_path "$dst")"
    elif [[ ",$flags," == *",always,"* ]] || command -v "$app" > /dev/null 2>&1; then
      printf '  ✗ %-10s 未生成（跑一次 `omakase ui-theme <主题>`）：%s\n' "$app" "$(_shrink_path "$dst")"
    else
      printf '  - %-10s 未安装，跳过\n' "$app"
    fi
  done < <(render_targets)
  [ "$missing" -eq 0 ] || printf '  → %s 处模板缺失，相关主题渲染会失败\n' "$missing"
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
    printf '  %s %s：%s 已引用\n' "✓" "$name" "$(_shrink_path "$found")"
  elif [ -n "$first" ]; then
    printf '  %s %s：%s 等 %s 个文件里都没引用到 `%s`%s\n' \
      "✗" "$name" "$(_shrink_path "$first")" "$#" "$needle" "${hint:+（$hint）}"
  else
    printf '  %s %s：没有文件可查%s\n' "✗" "$name" "${hint:+（$hint）}"
  fi
}

doctor_wiring() {
  local cfg="$XDG_CONFIG_HOME"
  printf '\n生成物接线\n'

  if [ -f "$cfg/rofi/colors.rasi" ]; then
    printf '  ✓ rofi colors.rasi 已生成\n'
  else
    printf '  ✗ rofi colors.rasi 缺失：先跑一次 `omakase ui-theme <主题>`，否则 ui-menu/ui-keys 起不来\n'
  fi

  # 插件自己的 rasi 由各插件的 render.conf 声明，已在「渲染声明」段逐个检查，这里不单独列名字

  if command -v polybar > /dev/null 2>&1; then
    _wire polybar "colors.ini" 'colors.ini 缺失时 polybar 启动失败' "$cfg"/polybar/*.ini
    _wire 'polybar 模块' "plugins/polybar.ini" \
      '在自己的 polybar 配置里 include-file 指向 plugins/polybar.ini' "$cfg"/polybar/*.ini
    # 模块硬依赖 font-2 / font-3 / font-5 三个槽位（format-font / label-font），缺了图标是空白
    local -a pbfiles=("$cfg"/polybar/*.ini "$cfg"/polybar/*/*.ini)
    if [ -f "${pbfiles[0]}" ]; then
      local slot missing_slots=()
      for slot in 2 3 5; do
        grep -qE "^[[:space:]]*font-${slot}[[:space:]]*=" "${pbfiles[@]}" 2> /dev/null || missing_slots+=("font-$slot")
      done
      [ "${#missing_slots[@]}" -eq 0 ] ||
        printf '  ✗ polybar 配置缺字体槽：%s（模块的 format-font/label-font 指向它们，缺了图标会空白）\n' "${missing_slots[*]}"
    fi
  fi
  if command -v alacritty > /dev/null 2>&1; then
    _wire alacritty "colors.toml" '需在 [general] import 里引入' "$cfg"/alacritty/alacritty.toml
  fi
  if command -v ghostty > /dev/null 2>&1; then
    _wire ghostty "colors.conf" '需 config-file/theme 指向 colors.conf' "$cfg"/ghostty/config*
  fi
  if command -v bspwm > /dev/null 2>&1; then
    _wire bspwm "colors.sh" '需 source ~/.config/bspwm/colors.sh' "$cfg"/bspwm/bspwmrc
  fi
  if command -v zathura > /dev/null 2>&1; then
    _wire zathura "colors.conf" '需 include colors.conf' "$cfg"/zathura/zathurarc
  fi
  if command -v fcitx5 > /dev/null 2>&1; then
    _wire fcitx5 "Theme=omakase" '需一次性设 Theme=omakase' "$cfg"/fcitx5/conf/classicui.conf
  fi
  if command -v urxvt > /dev/null 2>&1; then
    _wire urxvt "Xresources.d" '需 cpp #include 引 Xresources.d/*' "$cfg"/X11/Xresources "$HOME"/.Xresources
  fi

  local f
  for f in "$cfg/gtk-3.0/gtk.css" "$cfg/gtk-4.0/gtk.css"; do
    if [ -f "$f" ]; then
      printf '  ✓ %s（整文件接管，勿手改）\n' "$(_shrink_path "$f")"
    fi
  done

  if command -v btop > /dev/null 2>&1; then
    _wire btop "color_theme = \"omakase\"" 'btop 要一次性设 color_theme = "omakase"' "$cfg"/btop/btop.conf
  fi
  if command -v dunst > /dev/null 2>&1; then
    if [ -f "$cfg/dunst/dunstrc.d/colors.conf" ]; then
      printf '  ✓ dunst：dunstrc.d/colors.conf 已生成\n'
    else
      printf '  ✗ dunst：dunstrc.d/colors.conf 不存在\n'
    fi
  fi

  local -a confs=()
  mapfile -t confs < <(sxhkd_conf_files)
  if [ "${#confs[@]}" -eq 0 ]; then
    printf '  ✗ sxhkd：%s 下没有任何配置\n' "$(_shrink_path "$SXHKD_CONF_DIR")"
  else
    printf '  ✓ sxhkd：加载 %s 个配置\n' "${#confs[@]}"
    for f in "${confs[@]}"; do printf '      %s\n' "$(_shrink_path "$f")"; done
  fi
}

doctor_wallpaper() {
  local ok="✓" no="✗" style st
  printf '\n壁纸\n'
  style="$(wallpaper_current 2> /dev/null || true)"
  if [ -n "$style" ] && wallpaper_validate "$style"; then
    printf '  %s 当前风格：%s\n' "$ok" "$style"
  elif [ -n "$style" ]; then
    printf '  %s 当前风格 %s 不在图源目录（%s）\n' "$no" "$style" "$(_shrink_path "$WALLPAPER_DIR")"
  else
    printf '  %s 没有记录风格（跑一次 `omakase ui-wallpaper`）\n' "$no"
  fi

  local wcmd preset
  wcmd="$(omakase_conf wallpaper_command)"
  case "$wcmd" in
    @*)
      preset="${wcmd#@}"
      if [ -n "${WALLPAPER_PRESETS["$preset"]:-}" ]; then
        printf '  %s 后端预设：@%s\n' "$ok" "$preset"
      else
        printf '  %s 后端预设 @%s 不存在（可选：%s）\n' "$no" "$preset" "${!WALLPAPER_PRESETS[*]}"
      fi
      ;;
    *)
      preset="${wcmd%% *}"
      if [ -x "$preset" ] || command -v "$preset" > /dev/null 2>&1; then
        printf '  %s 后端命令：%s\n' "$ok" "$preset"
      else
        printf '  %s 后端命令不存在：%s（旧版这里填的是 dwall 路径，现在写 @预设 或完整命令）\n' "$no" "$preset"
      fi
      ;;
  esac

  if command -v crontab > /dev/null 2>&1; then
    local n
    n="$(crontab -l 2> /dev/null | grep -cF -- 'omakase' || true)"
    if [ "${n:-0}" -gt 0 ]; then
      printf '  %s crontab 里还有 %s 条 omakase 条目：crontab -l | grep -v omakase | crontab -\n' "$no" "$n"
    fi
  fi

  st="$(systemctl --user is-enabled omakase-wallpaper.timer 2> /dev/null || true)"
  if [ "$st" = "enabled" ]; then
    printf '  %s 每小时轮换：omakase-wallpaper.timer 已启用\n' "$ok"
  else
    printf '  %s 每小时轮换：omakase-wallpaper.timer 未启用（%s）\n' "$no" "${st:-not-found}"
    printf '     systemctl --user enable --now omakase-wallpaper.timer\n'
  fi

  st="$(systemctl --user is-active omakase-wallpaper.timer 2> /dev/null || true)"
  if [ "$st" = "active" ]; then
    local next_us next_at=""
    next_us="$(systemctl --user show omakase-wallpaper.timer -p NextElapseUSecRealtime --value 2> /dev/null)"
    case "$next_us" in
      '' | 0 | n/a) ;;
      *) next_at="$next_us" ;;
    esac
    printf '  %s timer 正在运行%s\n' "$ok" "${next_at:+（下次 $next_at）}"
  else
    printf '  %s timer 未运行（%s）\n' "$no" "${st:-inactive}"
  fi

  if [ -z "${DISPLAY:-}" ]; then
    printf '  - 无 DISPLAY，跳过根窗口检查\n'
  elif xprop -root _XROOTPMAP_ID 2> /dev/null | grep -q 'PIXMAP'; then
    printf '  %s 根窗口有背景\n' "$ok"
  else
    printf '  %s 根窗口没有背景：`omakase ui-wallpaper %s` 或看 logs/session.log\n' "$no" "${style:-<风格>}"
  fi
}

# 屏保：缺 feh/xprintidle 或图源为空时守护进程会静默退出，这里提前暴露
doctor_screensaver() {
  local ok="✓" no="✗" dir count
  printf '\n屏保\n'
  for cmd in feh xprintidle; do
    if command -v "$cmd" > /dev/null 2>&1; then
      printf '  %s %s\n' "$ok" "$cmd"
    else
      printf '  %s %s（缺，屏保不会启动）\n' "$no" "$cmd"
    fi
  done
  dir="$(omakase_conf screensaver_dir)"
  [ -n "$dir" ] || dir="$(omakase_conf wallpaper_dir)"
  [ -n "$dir" ] || dir="$OMAKASE_HOME/vendor/dynamic-wallpaper/images"
  if [ ! -d "$dir" ]; then
    printf '  %s 图源目录不存在：%s\n' "$no" "$(_shrink_path "$dir")"
    return 0
  fi
  count="$(find "$dir" -type f \( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' \) 2> /dev/null | head -n 200 | wc -l)"
  if [ "$count" -gt 0 ]; then
    printf '  %s 图源 %s（至少 %s 张）\n' "$ok" "$(_shrink_path "$dir")" "$count"
  else
    printf '  %s 图源目录里没有图片：%s（submodule 未初始化？）\n' "$no" "$(_shrink_path "$dir")"
  fi
}

# 清单里是手写的路径（$HOME/...）：仓库不在默认位置时会指向不存在的文件，
# 而 polybar 遇到缺失的 include-file 会直接退出，所以替使用者看一眼。
doctor_plugin_includes() { # <清单文件>
  local list="$1" inc inc_exp broken=()
  [ -f "$list" ] || return 0
  while IFS= read -r inc; do
    inc="${inc#*=}"
    inc="${inc#"${inc%%[![:space:]]*}"}"
    inc="${inc%"${inc##*[![:space:]]}"}"
    case "$inc" in
      '') continue ;;
      *'/plugins/'*)
        # 只做前缀展开，不用 eval：这行来自配置文本，不做命令求值也不分词
        case "$inc" in
          '$HOME/'*) inc_exp="$HOME/${inc:6}" ;;
          ~/*) inc_exp="$HOME/${inc:2}" ;;
          *) inc_exp="$inc" ;;
        esac
        # 第一方条目形如 …/plugins/<id>/polybar.ini；第三方生成物是 …/polybar/plugins.ini（不属于这里）
        case "$inc_exp" in
          */plugins/*/*.ini) [ -f "$inc_exp" ] || broken+=("$inc") ;;
        esac
        ;;
    esac
  done < <(grep -E '^[[:space:]]*include-file' "$list")
  if [ "${#broken[@]}" -gt 0 ]; then
    printf '  ✗ %s 里有 %s 条 include 指向不存在的文件（仓库不在默认位置？）：\n' "${list##*/}" "${#broken[@]}"
    printf '      %s\n' "${broken[@]}"
  fi
}

# 插件读的配置键必须在它自己（或系统）的 defaults 里声明过：
# 运行时 `omakase config` 没有第二份默认值，拼错或漏声明只会静默拿到空。
doctor_plugin_conf_keys() {
  local id bin file key declared
  local -a bad=()
  declared=" $(omakase_conf_keys | tr '\n' ' ') "
  while IFS= read -r id; do
    bin="$(plugin_field "$id" bin)"
    [ -n "$bin" ] || continue
    file="$(plugin_dir "$id")/$bin"
    [ -f "$file" ] || continue
    while IFS= read -r key; do
      case "$declared" in *" $key "*) continue ;; esac
      bad+=("$id:$key")
    done < <(grep -oE 'omakase[ _]conf(_list)?[[:space:]]+[^;)#|]*' "$file" 2> /dev/null |
      sed -E 's/^omakase[ _]conf(_list)?[[:space:]]+//' |
      tr ' ' '\n' | grep -E '^[a-z][a-z0-9_]*$' | sort -u)
  done < <(plugin_ids)
  if [ "${#bad[@]}" -gt 0 ]; then
    printf '  ✗ 读了未声明的配置键：%s\n' "${bad[*]}"
    printf '    → 键要写进插件自己的 defaults.conf（默认值只有这一个来源）\n'
  fi
}

doctor_plugins() {
  local ok="✓" no="✗" dash="-" id state deps any=0
  printf '\n插件\n'
  while IFS= read -r id; do
    state="$(plugin_state "$id")"
    deps="$(plugin_missing_deps "$id")"
    any=1
    case "$state" in
      enabled) printf '  %s %-12s %s\n' "$ok" "$id" "$(plugin_field "$id" name)" ;;
      bundled) printf '  %s %-12s %s\n' "$ok" "$id" "$(plugin_field "$id" name)" ;;
      disabled) printf '  %s %-12s %s（未启用）\n' "$dash" "$id" "$(plugin_field "$id" name)" ;;
      blocked) printf '  %s %-12s %s（缺 %s）\n' "$no" "$id" "$(plugin_field "$id" name)" "$deps" ;;
    esac
  done < <(plugin_ids)
  [ "$any" = 1 ] || printf '  （没有发现插件）\n'

  # 有 plugin.conf 但 id 缺失/非法的目录：插件会静默消失，必须报出来
  local bad
  while IFS= read -r bad; do
    [ -n "$bad" ] && printf '  %s %s\n' "$no" "$bad"
  done < <(plugin_bad_dirs)

  local kind alias who
  while IFS=$'\t' read -r kind alias who; do
    [ -n "$kind" ] || continue
    case "$kind" in
      reserved) printf '  %s 插件 %s 的 alias「%s」是保留字（%s），不会生效\n' "$no" "$who" "$alias" "${PLUGIN_ALIAS_RESERVED[*]}" ;;
      duplicate) printf '  %s 两个插件抢同一个 alias「%s」：%s（只有第一个生效）\n' "$no" "$alias" "$who" ;;
    esac
  done < <(plugin_alias_conflicts)

  local f
  for f in "$PLUGINS_POLYBAR_OUT" "$PLUGINS_SXHKD_OUT"; do
    if [ ! -f "$f" ]; then
      printf '  %s %s 不存在（跑一次 omakase-setup 或 omakase plugin render）\n' "$no" "$(_shrink_path "$f")"
    fi
  done

  local stale=()
  while IFS= read -r id; do
    plugin_wired "$id" || stale+=("$id")
  done < <(plugin_merged_ids)
  if [ "${#stale[@]}" -gt 0 ]; then
    printf '  %s 生成物少了这些插件的段落：%s（跑一次 omakase plugin render）\n' "$no" "${stale[*]}"
  elif [ "$any" = 1 ]; then
    printf '  %s 生成物与启用列表一致\n' "$ok"
  fi

  local wired=0 cfgdir="${XDG_CONFIG_HOME:-$HOME/.config}/polybar" cfg
  for cfg in "$cfgdir"/*.ini; do
    [ -f "$cfg" ] || continue
    grep -q "plugins/polybar.ini" "$cfg" 2> /dev/null && wired=1 && break
  done
  if [ "$wired" = 0 ] && [ "$any" = 1 ]; then
    printf '  %s 没有任何 polybar 配置引用 plugins/polybar.ini：插件里的 bar 模块不会显示\n' "$dash"
  fi

  doctor_plugin_includes "$OMAKASE_HOME/plugins/polybar.ini"
  doctor_plugin_conf_keys
  if command -v polybar > /dev/null 2>&1 && ! pgrep -x polybar > /dev/null 2>&1; then
    printf '  %s polybar 没在运行：插件里的 bar 模块看不到（插件本身不受影响）\n' "$dash"
  fi
}

doctor() {
  local version
  version="$(cat "$OMAKASE_HOME/VERSION" 2> /dev/null || printf 'dev')"
  local state_home config_dir cache_dir
  state_home="$(path.state_dir)"
  config_dir="$(path.config_dir)"
  cache_dir="$(path.cache_dir)"
  printf 'omakase %s\n\n' "$version"

  # 目录：存在且可写才算 ✓（不猜、不自动创建）
  _dir_mark() {
    if [ ! -d "$1" ]; then
      printf '✗ 不存在'
    elif [ -w "$1" ]; then
      printf '✓'
    else
      printf '✗ 不可写'
    fi
  }
  printf '路径\n'
  printf '  %s OMAKASE_HOME  %s\n' "$(_dir_mark "$OMAKASE_HOME")" "$OMAKASE_HOME"
  printf '  %s 产物目录      %s\n' "$(_dir_mark "$config_dir")" "$config_dir"
  printf '  %s 状态目录      %s\n' "$(_dir_mark "$state_home")" "$state_home"
  printf '  %s 缓存目录      %s\n' "$(_dir_mark "$cache_dir")" "$cache_dir"
  if [ -f "$state_home/theme/current" ]; then
    printf '  ✓ 当前主题      %s\n' "$(cat "$state_home/theme/current")"
  else
    printf '  - 当前主题      未设置（跑一次 `omakase ui-theme`）\n'
  fi

  printf '\n配置（生效值；`*` = 被本地配置覆盖）\n'
  if [ -f "$OMAKASE_CONF_LOCAL" ]; then
    printf '  本地配置 %s\n' "$(_shrink_path "$OMAKASE_CONF_LOCAL")"
  else
    printf '  本地配置 未创建（%s）\n' "$(_shrink_path "$OMAKASE_CONF_LOCAL")"
  fi
  if [ -f "$OMAKASE_CONF_LOCAL" ]; then
    local -A known=()
    local line k
    while IFS= read -r key; do known["$key"]=1; done < <(omakase_conf_keys)
    while IFS= read -r line; do
      case "$line" in '' | '#'*) continue ;; esac
      case "$line" in
        *=*) ;;
        *)
          printf '  ✗ 本地配置这一行没有 `=`：%s\n' "$line"
          continue
          ;;
      esac
      k="${line%%=*}"
      k="${k//[[:space:]]/}"
      if [ -z "${known[$k]:-}" ]; then
        printf '  ✗ 本地配置里未知 key：%s（不会生效）\n' "$k"
      fi
    done < "$OMAKASE_CONF_LOCAL"
  fi

  local vk vv vd
  while IFS= read -r vk; do
    vd="$(omakase_conf_default "$vk")"
    case "$vd" in '' | *[!0-9]*) continue ;; esac
    vv="$(omakase_conf "$vk" "")"
    [ -n "$vv" ] || continue
    case "$vv" in
      *[!0-9]*) printf '  ✗ %s 不是数字：%s\n' "$vk" "$vv" ;;
    esac
  done < <(omakase_conf_keys)
  local dup
  while IFS= read -r dup; do
    [ -n "$dup" ] && printf '  ✗ %s 被多个 defaults 文件重复声明（后者覆盖前者）\n' "$dup"
  done < <(omakase_conf_duplicate_keys)
  # 枚举型的核心键值域写在这里；osd 的取值来自 lib/api/notify.sh 的 osd_backend_names，加后端不用改这里
  local osd_backends
  osd_backends="$(osd_backend_names | tr '\n' ' ')"
  for vk in osd x_screensaver; do
    vv="$(omakase_conf "$vk" "")"
    if [ -z "$vv" ]; then
      printf '  ✗ %s 被置空（删掉这一行用默认值）\n' "$vk"
      continue
    fi
    case "$vk:$vv" in
      osd:*)
        case " $osd_backends " in
          *" ${vv} "*) ;;
          *) printf '  ✗ osd 只能是 %s：%s\n' "${osd_backends% }" "$vv" ;;
        esac
        ;;
      x_screensaver:off | x_screensaver:leave) ;;
      x_screensaver:*) printf '  ✗ x_screensaver 只能是 off / leave：%s\n' "$vv" ;;
    esac
  done
  # 插件自己的键（如 powermenu_advanced）由插件在运行时校验并提示，doctor 不替它维护枚举
  for vk in capture_mode capture_mode_native; do
    vv="$(omakase_conf "$vk" "")"
    [ -n "$vv" ] || continue
    local w="${vv%%x*}" h="${vv##*x}" bad=0
    case "$vv" in *x*x*) bad=1 ;; esac
    case "$w" in '' | *[!0-9]* | 0*) bad=1 ;; esac
    case "$h" in '' | *[!0-9]* | 0*) bad=1 ;; esac
    [ "$bad" = 0 ] || printf '  ✗ %s 应形如 2560x1440：%s\n' "$vk" "$vv"
  done

  local key value mark
  while IFS= read -r key; do
    [ -n "$key" ] || continue
    value="$(omakase_conf "$key")"
    if grep -qE "^[[:space:]]*${key}=" "$OMAKASE_CONF_LOCAL" 2> /dev/null; then mark=" *"; else mark=""; fi
    printf '  %-24s %s%s\n' "$key" "${value:-（空）}" "$mark"
  done < <(omakase_conf_keys)

  local term_pref term_found="" t
  term_pref="$(omakase_conf terminal)"
  for t in "${term_pref:-}" ghostty alacritty x-terminal-emulator xterm; do
    [ -n "$t" ] || continue
    if command -v "$t" > /dev/null 2>&1; then
      term_found="$t"
      break
    fi
  done
  printf '  终端：偏好=%s，实际可用=%s\n' "${term_pref:-未设置}" "${term_found:-无}"

  doctor_deps

  local vol=""
  for t in wpctl pactl amixer; do
    if command -v "$t" > /dev/null 2>&1; then
      vol="$t"
      break
    fi
  done
  printf '\n音量后端（wpctl / pactl / amixer 任一）\n'
  if [ -n "$vol" ]; then
    printf '  ✓ %s\n' "$vol"
  else
    printf '  ✗ 一个都没有：音量键与 OSD 不可用\n'
  fi

  printf '\n会话（systemd user）\n'
  if systemctl --user show-environment 2> /dev/null | grep -q '^DISPLAY='; then
    printf '  ✓ user 环境里有 DISPLAY\n'
  else
    printf '  ✗ user 环境里没有 DISPLAY：session / 屏保 / sxhkd 会空转\n'
    printf '     修法：会话启动脚本里 `systemctl --user import-environment DISPLAY XAUTHORITY`\n'
  fi
  local u st
  local linger
  linger="$(loginctl show-user "$(id -un)" -p Linger --value 2> /dev/null || printf 'no')"
  for u in omakase-session.service omakase-session-watch.service omakase-screensaver.service omakase-screensaver-dbus.service omakase-sxhkd.service; do
    # watch 只在 linger 开着时才会启动（unit 里的 ConditionPathExists）
    if [ "$u" = omakase-session-watch.service ] && [ "$linger" != "yes" ]; then
      printf '  ✓ %s（linger=no，不需要）\n' "$u"
      continue
    fi
    st="$(systemctl --user is-active "$u" 2> /dev/null || true)"
    if [ "$st" = "active" ]; then
      printf '  ✓ %s\n' "$u"
    else
      local result
      result="$(systemctl --user show "$u" -p Result --value 2> /dev/null || true)"
      printf '  ✗ %s（%s%s）\n' "$u" "${st:-not-found}" "${result:+，上次结果 $result}"
      printf '     systemctl --user status %s / journalctl --user -u %s\n' "$u" "$u"
    fi
  done

  doctor_render_conf
  doctor_plugins
  doctor_wiring
  doctor_wallpaper
  doctor_screensaver

  local -a names=()
  mapfile -t names < <(theme_names)
  printf '\n生成物\n'
  local sig_file="$state_home/render.sig" cur_sig=""
  cur_sig="$(render_signature || true)"
  if [ -z "$cur_sig" ]; then
    printf '  ✗ 算不出渲染签名（模板目录缺失？检查 %s）\n' "$OMAKASE_THEMES_DIR/templates"
  elif [ -f "$sig_file" ]; then
    if [ "$(cat "$sig_file" 2> /dev/null)" = "$cur_sig" ]; then
      printf '  ✓ 生成物与当前模板一致\n'
    else
      printf '  ✗ 生成物来自旧模板/旧版本，跑一次 `omakase ui-theme %s` 刷新\n' \
        "$(cat "$state_home/theme/current" 2> /dev/null || printf '<当前主题>')"
    fi
  else
    printf '  - 还没有渲染记录（跑一次 `omakase ui-theme <主题>` 会留下）\n'
  fi

  printf '\n主题（%s 个）\n' "${#names[@]}"
  local n
  for n in "${names[@]}"; do printf '  %s\n' "$n"; done

  printf '\n开关（缺依赖的开关不在这里）\n'
  local key label state any=0
  while IFS=$'\t' read -r key label state; do
    printf '  %-20s %s：%s\n' "$key" "$label" "$(state_mark "$state")"
    any=1
  done < <(toggle_lines)
  [ "$any" = 1 ] || printf '  （无）\n'
}

_register() {
  args.name "omakase doctor"
  args.init "体检与依赖清单"
  args.add_subcommand deps "依赖清单：一行一包「<包名>\t<分节>\t<present|missing>」，--missing 只列缺的" deps_cli
  args.add_subcommand artifacts "产物清单：本项目会写入的文件（一行一个绝对路径）" artifacts_cli
}

main() {
  _register
  args.process "$@"

  # 没给子命令：跑体检。保持边跑边打（依赖探测、systemctl 不缓冲），退出码从落盘输出里判
  local log rc=0
  log="$(mktemp)"
  trap 'rm -f "$log"' EXIT
  doctor 2>&1 | tee "$log"
  grep -q '✗' "$log" && rc=1
  return "$rc"
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  set -euo pipefail
  main "$@"
fi
