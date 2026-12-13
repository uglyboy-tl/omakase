#!/usr/bin/env bash
# doctor.sh - 体检：`omakase doctor`（依赖清单是它的 `deps` 子命令）
#   omakase doctor deps          依赖清单：一行一包 <包名>\t<分节>\t<present|missing>
#
# 内容会拉进 render / 开关 / 壁纸 / OSD 一整串，所以不挂在 omakase 每次启动的路径上。

# import.sh 自己有重入保护：同进程里已加载就直接返回，子进程里重新装
_self="$(readlink -f "${BASH_SOURCE[0]}")"
source "${_self%/*}/core/import.sh"

import core/args config doctor/config doctor/plugin plugin/alias ui-keys sys-sxhkd ui-wallpaper api/notify api/power/screensaver
# themes/ 是独立层：诊断要读它的内部（细粒度函数），只能 source；
# 配置值用 render_config_load 走 `omakase config`，和入口保持同一条路径。
source "${_self%/*}/../themes/palette.sh"
unset _self

_shrink_path() { printf '%s' "${1/#$HOME/~}"; }

_ok() { printf '  ✓ %s\n' "$*"; }
_bad() { printf '  ✗ %s\n' "$*"; }
_note() { printf '  - %s\n' "$*"; }

# systemd user unit 的某个属性；unit 不存在时为空
_unit_field() { systemctl --user show "$1" -p "$2" --value 2> /dev/null || true; }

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
  local section pkg check desc cur=""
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
      _ok "$pkg"
      continue
    fi
    case "$section" in
      core) _bad "$pkg（缺）：$desc" ;;
      theme) _note "$pkg（未装，主题会跳过它）" ;;
      *) _note "$pkg（未装）：$desc" ;;
    esac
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
  local cfg="${XDG_CONFIG_HOME:-$HOME/.config}" f app needle hint files
  printf '\n生成物接线\n'

  if [ -f "$cfg/rofi/base.rasi" ]; then
    printf '  ✓ rofi base.rasi 已生成\n'
  else
    printf '  ✗ rofi base.rasi 缺失：先跑一次 `omakase ui-theme <主题>`，否则 ui-menu/ui-keys 起不来\n'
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
  if command -v polybar > /dev/null 2>&1; then
    local -a pbfiles=("$cfg"/polybar/*.ini "$cfg"/polybar/*/*.ini)
    if [ -f "${pbfiles[0]}" ]; then
      local slot missing=()
      for slot in 2 3 5; do
        grep -qE "^[[:space:]]*font-${slot}[[:space:]]*=" "${pbfiles[@]}" 2> /dev/null || missing+=("font-$slot")
      done
      [ "${#missing[@]}" -eq 0 ] ||
        printf '  ✗ polybar 配置缺字体槽：%s（模块的 format-font/label-font 指向它们，缺了图标会空白）\n' "${missing[*]}"
    fi

    # include-file 目标不存在时 polybar 直接起不来，比图标空白更严重
    # 相对路径相对写它的那个 ini，所以 grep 要带文件名（-H）
    local src inc target tilde='~'
    while IFS= read -r item; do
      src="${item%%:*}"
      inc="${item#*:}"
      inc="${inc#*:}"
      [ -n "$inc" ] || continue
      case "$inc" in
        '$HOME/'*) target="$HOME/${inc#\$HOME/}" ;;
        "$tilde"/*) target="$HOME/${inc#"$tilde"/}" ;;
        /*) target="$inc" ;;
        *) target="${src%/*}/$inc" ;;
      esac
      [ -f "$target" ] || printf '  ✗ polybar include 目标缺失：%s（%s）\n' "$inc" "$(_shrink_path "$target")"
    done < <(
      grep -HnE '^[[:space:]]*include-file[[:space:]]*=' "${pbfiles[@]}" 2> /dev/null |
        sed 's/^\([^:]*:[0-9]*:\)[^=]*=[[:space:]]*/\1/; s/[[:space:]]*;.*$//; s/[[:space:]]*$//'
    )
  fi

  for f in "$cfg/gtk-3.0/gtk.css" "$cfg/gtk-4.0/gtk.css"; do
    [ -f "$f" ] && printf '  ✓ %s（整文件接管，勿手改）\n' "$(_shrink_path "$f")"
  done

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
    # 框架标签指向的键位已经不在任何 sxhkd 配置里：菜单会列出按了没反应的快捷键
    # sxhkd 支持花括号展开（XF86Audio{RaiseVolume,LowerVolume}），必须用展开后的键位比
    local parsed="" key
    parsed="$("$SXHKD_CMD" "${confs[@]}" 2> /dev/null)" || parsed=""
    if [ -z "$parsed" ]; then
      printf '  - 解析不出 sxhkd 键位（缺 python3 或脚本报错），跳过标签检查\n'
    else
      local -A seen=()
      while IFS=$'\t' read -r _ key _; do
        [ -n "$key" ] && seen["$key"]=1
      done <<< "$parsed"
      local -a stale=()
      for key in "${!KEYS_LABEL[@]}"; do
        [ -n "${seen[$key]:-}" ] || stale+=("$key")
      done
      # 只是菜单里会多出按了没反应的条目，不影响功能，所以给提示级
      [ "${#stale[@]}" -eq 0 ] ||
        printf '  - KEYS_LABEL 里这些键位已不在 sxhkd 配置中（菜单会多出无效项）：%s\n' \
          "$(printf '%s\n' "${stale[@]}" | sort | tr '\n' ' ' | sed 's/ $//')"
    fi
  fi
}

doctor_wallpaper() {
  local style st
  printf '\n壁纸\n'
  style="$(wallpaper_current 2> /dev/null || true)"
  if [ -n "$style" ] && wallpaper_validate "$style"; then
    _ok "当前风格：$style"
  elif [ -n "$style" ]; then
    _bad "当前风格 $style 不在图源目录（$(_shrink_path "$WALLPAPER_DIR")）"
  else
    _bad '没有记录风格（跑一次 `omakase ui-wallpaper`）'
  fi

  local wcmd preset
  wcmd="$(omakase_conf wallpaper_command)"
  case "$wcmd" in
    @*)
      preset="${wcmd#@}"
      if [ -n "${WALLPAPER_PRESETS["$preset"]:-}" ]; then
        _ok "后端预设：@$preset"
      else
        _bad "后端预设 @$preset 不存在（可选：${!WALLPAPER_PRESETS[*]}）"
      fi
      ;;
    *)
      preset="${wcmd%% *}"
      if [ -x "$preset" ] || command -v "$preset" > /dev/null 2>&1; then
        _ok "后端命令：$preset"
      else
        _bad "后端命令不存在：$preset（旧版这里填的是 dwall 路径，现在写 @预设 或完整命令）"
      fi
      ;;
  esac

  if command -v crontab > /dev/null 2>&1; then
    local n
    n="$(crontab -l 2> /dev/null | grep -cF -- 'omakase' || true)"
    if [ "${n:-0}" -gt 0 ]; then
      _bad "crontab 里还有 $n 条 omakase 条目：crontab -l | grep -v omakase | crontab -"
    fi
  fi

  st="$(_unit_field omakase-wallpaper.timer UnitFileState)"
  if [ "$st" = "enabled" ]; then
    _ok "每小时轮换：omakase-wallpaper.timer 已启用"
  else
    _bad "每小时轮换：omakase-wallpaper.timer 未启用（${st:-not-found}）"
    printf '     systemctl --user enable --now omakase-wallpaper.timer\n'
  fi

  st="$(_unit_field omakase-wallpaper.timer ActiveState)"
  if [ "$st" = "active" ]; then
    local next_us next_at=""
    next_us="$(_unit_field omakase-wallpaper.timer NextElapseUSecRealtime)"
    case "$next_us" in
      '' | 0 | n/a) ;;
      *) next_at="$next_us" ;;
    esac
    _ok "timer 正在运行${next_at:+（下次 $next_at）}"
  else
    _bad "timer 未运行（${st:-inactive}）"
  fi

  if [ -z "${DISPLAY:-}" ]; then
    _note "无 DISPLAY，跳过根窗口检查"
  elif xprop -root _XROOTPMAP_ID 2> /dev/null | grep -q 'PIXMAP'; then
    _ok "根窗口有背景"
  else
    _bad "根窗口没有背景：跑一次 omakase ui-wallpaper ${style:-<风格>}，或看 logs/session.log"
  fi
}

# 屏保：先看谁在服务（本项目的服务 / 系统自带），再看画面所需的依赖与图源
doctor_screensaver() {
  local dir count
  printf '\n屏保\n'
  if ! ss_resolve; then
    _bad "没有屏保服务（xscreensaver 没在跑，名单里的 D-Bus 名字也都没人占）"
    return 0
  fi
  if [ "$SS_PROVIDER" = xscreensaver ]; then
    _ok "服务：xscreensaver（用户自己跑的）"
  else
    _ok "服务：$SS_BUS"
  fi

  # 系统自带屏保时，画面与图源由它决定，这里只报服务归属
  if [ "$(_unit_field omakase-screensaver.service ActiveState)" != active ]; then
    return 0
  fi
  if ! command -v feh > /dev/null 2>&1 || ! command -v xprintidle > /dev/null 2>&1; then
    _note "缺 feh 或 xprintidle：只用 X 自带的黑屏"
    return 0
  fi
  _ok "feh + xprintidle：轮播图片"
  dir="$(omakase_conf screensaver_dir)"
  [ -n "$dir" ] || dir="$(omakase_conf wallpaper_dir)"
  [ -n "$dir" ] || dir="$OMAKASE_HOME/vendor/dynamic-wallpaper/images"
  if [ ! -d "$dir" ]; then
    _bad "图源目录不存在：$(_shrink_path "$dir")"
    return 0
  fi
  count="$(find "$dir" -type f \( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' \) 2> /dev/null | head -n 200 | wc -l)"
  if [ "$count" -gt 0 ]; then
    _ok "图源 $(_shrink_path "$dir")（至少 $count 张）"
  else
    _bad "图源目录里没有图片：$(_shrink_path "$dir")（submodule 未初始化？）"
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
  local id dir fp name bin requires file key declared
  local -a bad=()
  declared=" $(doctor_conf_keys | tr '\n' ' ') "
  while IFS=$'\t' read -r id dir fp name bin requires; do
    [ -n "$bin" ] || continue
    file="$dir/$bin"
    [ -f "$file" ] || continue
    while IFS= read -r key; do
      case "$declared" in *" $key "*) continue ;; esac
      bad+=("$id:$key")
    done < <(grep -oE 'omakase[ _]conf(_list)?[[:space:]]+[^;)#|]*' "$file" 2> /dev/null |
      sed -E 's/^omakase[ _]conf(_list)?[[:space:]]+//' |
      tr ' ' '\n' | grep -E '^[a-z][a-z0-9_]*$' | sort -u)
  done < <(doctor_plugin_scan)
  if [ "${#bad[@]}" -gt 0 ]; then
    printf '  ✗ 读了未声明的配置键：%s\n' "${bad[*]}"
    printf '    → 键要写进插件自己的 defaults.conf（默认值只有这一个来源）\n'
  fi
}

_plugins_list() {
  local id dir fp name bin requires state any=0
  while IFS=$'\t' read -r id dir fp name bin requires; do
    any=1
    state="$(doctor_plugin_state "$id" "$fp" "$requires")"
    case "$state" in
      enabled | bundled) printf '  ✓ %-12s %s\n' "$id" "$name" ;;
      disabled) printf '  - %-12s %s（未启用）\n' "$id" "$name" ;;
      blocked) printf '  ✗ %-12s %s（缺 %s）\n' "$id" "$name" "$_PLUGIN_MISSING" ;;
    esac
  done < <(doctor_plugin_scan)
  [ "$any" = 1 ] || printf '  （没有发现插件）\n'
}

# 目录 id 缺失/非法与 alias 冲突：插件会静默消失或静默失效，必须报出来
_plugins_bad() {
  local bad kind alias who
  while IFS= read -r bad; do
    [ -n "$bad" ] && printf '  ✗ %s\n' "$bad"
  done < <(doctor_plugin_bad_dirs)
  while IFS=$'\t' read -r kind alias who; do
    [ -n "$kind" ] || continue
    case "$kind" in
      reserved) printf '  ✗ 插件 %s 的 alias「%s」是保留字（%s），不会生效\n' "$who" "$alias" "${PLUGIN_ALIAS_RESERVED[*]}" ;;
      duplicate) printf '  ✗ 两个插件抢同一个 alias「%s」：%s（只有第一个生效）\n' "$alias" "$who" ;;
    esac
  done < <(doctor_plugin_alias_conflicts)
}

_plugins_outputs() {
  local f id wired=0 cfgdir="${XDG_CONFIG_HOME:-$HOME/.config}/polybar" cfg
  local -a stale=() all=()
  mapfile -t all < <(doctor_plugin_scan | cut -f1)
  for f in "$_PLUGIN_OUT_POLYBAR" "$_PLUGIN_OUT_SXHKD"; do
    [ -f "$f" ] || printf '  ✗ %s 不存在（跑一次 omakase-setup 或 omakase plugin render）\n' "$(_shrink_path "$f")"
  done
  while IFS= read -r id; do
    doctor_plugin_wired "$id" || stale+=("$id")
  done < <(doctor_plugin_merged_ids)
  if [ "${#stale[@]}" -gt 0 ]; then
    printf '  ✗ 生成物少了这些插件的段落：%s（跑一次 omakase plugin render）\n' "${stale[*]}"
  elif [ "${#all[@]}" -gt 0 ]; then
    printf '  ✓ 生成物与启用列表一致\n'
  fi
  for cfg in "$cfgdir"/*.ini; do
    [ -f "$cfg" ] || continue
    grep -q "plugins/polybar.ini" "$cfg" 2> /dev/null && wired=1 && break
  done
  [ "$wired" = 1 ] || printf '  - 没有任何 polybar 配置引用 plugins/polybar.ini：插件里的 bar 模块不会显示\n'
}

doctor_plugins() {
  printf '\n插件\n'
  _plugins_list
  _plugins_bad
  _plugins_outputs
  doctor_plugin_includes "$OMAKASE_HOME/plugins/polybar.ini"
  doctor_plugin_conf_keys
}

_dir_mark() {
  if [ ! -d "$1" ]; then
    printf '✗ 不存在'
  elif [ -w "$1" ]; then
    printf '✓'
  else
    printf '✗ 不可写'
  fi
}

# 启用列表与开关状态指向的插件还在不在：删了插件后留下的记录会让产物悄悄少一段
# 会话里的常驻进程：不在时相关功能会静默降级
doctor_runtime() {
  printf '\n运行期\n'
  if pgrep -x polybar > /dev/null 2>&1; then
    _ok "polybar 在跑"
  else
    _note "polybar 没在跑（ui-polybar-popup 会退回默认定位）"
  fi
  if [ "$(omakase_conf osd)" = dunst ] && command -v dunst > /dev/null 2>&1; then
    if pgrep -x dunst > /dev/null 2>&1; then
      _ok "dunst 在跑"
    else
      _note "dunst 没在跑（notify / OSD 只会落 stdout）"
    fi
  fi
}

doctor_state() {
  printf '\n状态残留\n'
  local -A known=()
  local id f any=0
  while IFS=$'\t' read -r id _; do known["$id"]=1; done < <(plugin_scan_dirs)

  while IFS= read -r id; do
    [ -n "$id" ] || continue
    if [ -z "${known[$id]:-}" ]; then
      _bad "启用列表里的 $id 找不到插件目录（omakase plugin disable $id 清掉）"
      any=1
    elif plugin_bundled "$id"; then
      _note "第一方 $id 写进了启用列表（冗余，不影响功能）"
      any=1
    fi
  done < <(doctor_plugin_enabled_ids)

  for f in "$_PLUGIN_STATE_DIR"/*.toggle; do
    [ -f "$f" ] || continue
    id="${f##*/}"
    id="${id%.toggle}"
    [ -n "${known[$id]:-}" ] || {
      _note "开关状态 $id.toggle 对应的插件已删除（可删除该文件）"
      any=1
    }
  done

  [ "$any" = 1 ] || _ok "启用列表与开关状态都指向现存插件"
}

doctor_paths() {
  local state_home config_dir cache_dir
  state_home="$(path.state_dir)"
  config_dir="$(path.config_dir)"
  cache_dir="$(path.cache_dir)"
  printf 'omakase %s\n\n路径\n' "$(cat "$OMAKASE_HOME/VERSION" 2> /dev/null || printf 'dev')"
  printf '  %s OMAKASE_HOME  %s\n' "$(_dir_mark "$OMAKASE_HOME")" "$OMAKASE_HOME"
  printf '  %s 产物目录      %s\n' "$(_dir_mark "$config_dir")" "$config_dir"
  printf '  %s 状态目录      %s\n' "$(_dir_mark "$state_home")" "$state_home"
  printf '  %s 缓存目录      %s\n' "$(_dir_mark "$cache_dir")" "$cache_dir"
  if [ -f "$state_home/theme/current" ]; then
    local theme
    theme="$(cat "$state_home/theme/current" 2> /dev/null)"
    if theme_dir "$theme" > /dev/null 2>&1; then
      printf '  ✓ 当前主题      %s\n' "$theme"
    else
      printf '  ✗ 当前主题      %s（主题已不存在，跑一次 `omakase ui-theme <主题>`）\n' "$theme"
    fi
  else
    printf '  - 当前主题      未设置（跑一次 `omakase ui-theme`）\n'
  fi
}

# 本地配置：能解析、不写没声明的 key
doctor_config_file() {
  printf '\n配置（生效值；`*` = 被本地配置覆盖）\n'
  if [ ! -f "$OMAKASE_CONF_LOCAL_FILE" ]; then
    printf '  本地配置 未创建（%s）\n' "$(_shrink_path "$OMAKASE_CONF_LOCAL_FILE")"
    return 0
  fi
  printf '  本地配置 %s\n' "$(_shrink_path "$OMAKASE_CONF_LOCAL_FILE")"
  local -A known=()
  local line key
  while IFS= read -r key; do known["$key"]=1; done < <(doctor_conf_keys)
  while IFS= read -r line; do
    case "$line" in '' | '#'*) continue ;; esac
    case "$line" in
      *=*) ;;
      *)
        printf '  ✗ 本地配置这一行没有 `=`：%s\n' "$line"
        continue
        ;;
    esac
    key="${line%%=*}"
    key="${key//[[:space:]]/}"
    [ -n "${known[$key]:-}" ] || printf '  ✗ 本地配置里未知 key：%s（不会生效）\n' "$key"
    # 值含空格却没加引号：source 时会被当成「赋值 + 命令」，整行静默失效
    case "${line#*=}" in
      '' | \"*\" | \'*\') ;;
      *[[:space:]]*) printf '  ✗ 本地配置的值含空格但没加引号（整行不会生效）：%s\n' "$line" ;;
    esac
  done < "$OMAKASE_CONF_LOCAL_FILE"
}

# 数字与枚举：可选值来自 api/notify 的 osd_backend_names，加后端不用改这里
doctor_config_values() {
  local key value osd_backends w h bad
  while IFS= read -r key; do
    case "$(doctor_conf_default "$key")" in '' | *[!0-9]*) continue ;; esac
    value="$(omakase_conf "$key" "")"
    [ -n "$value" ] || continue
    case "$value" in *[!0-9]*) printf '  ✗ %s 不是数字：%s\n' "$key" "$value" ;; esac
  done < <(doctor_conf_keys)

  local dup
  while IFS= read -r dup; do
    [ -n "$dup" ] && printf '  ✗ %s 被多个 defaults 文件重复声明（后者覆盖前者）\n' "$dup"
  done < <(doctor_conf_duplicate_keys)

  osd_backends="$(osd_backend_names | tr '\n' ' ')"
  for key in osd x_screensaver; do
    value="$(omakase_conf "$key" "")"
    if [ -z "$value" ]; then
      printf '  ✗ %s 被置空（删掉这一行用默认值）\n' "$key"
      continue
    fi
    case "$key:$value" in
      osd:*)
        case " $osd_backends " in
          *" $value "*) ;;
          *) printf '  ✗ osd 只能是 %s：%s\n' "${osd_backends% }" "$value" ;;
        esac
        ;;
      x_screensaver:off | x_screensaver:leave) ;;
      x_screensaver:*) printf '  ✗ x_screensaver 只能是 off / leave：%s\n' "$value" ;;
    esac
  done

  for key in capture_mode capture_mode_native; do
    value="$(omakase_conf "$key" "")"
    [ -n "$value" ] || continue
    w="${value%%x*}" h="${value##*x}" bad=0
    case "$value" in *x*x*) bad=1 ;; esac
    case "$w" in '' | *[!0-9]* | 0*) bad=1 ;; esac
    case "$h" in '' | *[!0-9]* | 0*) bad=1 ;; esac
    [ "$bad" = 0 ] || printf '  ✗ %s 应形如 2560x1440：%s\n' "$key" "$value"
  done

  # 路径类：留空用内置默认，写了就必须可读
  local dir
  for key in wallpaper_dir screensaver_dir screenshot_dir; do
    dir="$(omakase_conf "$key" "")"
    [ -n "$dir" ] || continue
    if [ ! -d "$dir" ] || [ ! -r "$dir" ]; then
      printf '  ✗ %s 指向的目录不存在或不可读：%s\n' "$key" "$dir"
    fi
  done

  # 锁屏预设写错时 service.py 只记一行日志、静默不锁屏
  value="$(omakase_conf locker_command "")"
  case "$value" in
    @*)
      local want="${value#@}" have
      have="$(doctor_conf_locker_presets | tr '\n' ' ')"
      if [ -z "$have" ]; then
        printf '  - 读不到锁屏预设表（%s），跳过\n' "$(_shrink_path "$OMAKASE_HOME/lib/sys-screensaver/service.py")"
      else
        case " $have " in
          *" $want "*) ;;
          *) printf '  ✗ locker_command 的预设 @%s 不存在（可选：%s）\n' "$want" "${have% }" ;;
        esac
      fi
      ;;
  esac

  # 字体一个都没装时界面会回退到系统默认，用户不会收到任何提示
  local -a fonts=()
  mapfile -t fonts < <(
    printf '%s\n' "$(omakase_conf font_family "")"
    omakase_conf_list font_fallback
  )
  if ! command -v fc-list > /dev/null 2>&1; then
    printf '  - 缺 fc-list（fontconfig），跳过字体检查\n'
    return 0
  fi
  local font found=0
  for font in "${fonts[@]}"; do
    [ -n "$font" ] || continue
    # generic family 是别名，fc-list 里不会出现，不能当成「没装」
    case "$font" in monospace | sans-serif | serif | system-ui) found=1 && break ;; esac
    if fc-list -f '%{family[0]}\n' 2> /dev/null | grep -Fxq -- "$font"; then
      found=1
      break
    fi
  done
  [ "$found" = 1 ] || printf '  ✗ font_family / font_fallback 里的字体一个都没装\n'
}

doctor_config_dump() {
  local key value mark
  while IFS= read -r key; do
    [ -n "$key" ] || continue
    value="$(omakase_conf "$key")"
    if grep -qE "^[[:space:]]*${key}=" "$OMAKASE_CONF_LOCAL_FILE" 2> /dev/null; then mark=" *"; else mark=""; fi
    printf '  %-24s %s%s\n' "$key" "${value:-（空）}" "$mark"
  done < <(doctor_conf_keys)
}

doctor_config() {
  doctor_config_file
  doctor_config_values
  doctor_config_dump
}

doctor_backends() {
  local pref found="" cand
  pref="$(omakase_conf terminal)"
  for cand in "${pref:-}" ghostty alacritty x-terminal-emulator xterm; do
    [ -n "$cand" ] || continue
    if command -v "$cand" > /dev/null 2>&1; then
      found="$cand"
      break
    fi
  done
  printf '  终端：偏好=%s，实际可用=%s\n' "${pref:-未设置}" "${found:-无}"

  local vol=""
  for cand in wpctl pactl amixer; do
    if command -v "$cand" > /dev/null 2>&1; then
      vol="$cand"
      break
    fi
  done
  printf '\n音量后端（wpctl / pactl / amixer 任一）\n'
  if [ -n "$vol" ]; then
    _ok "$vol"
  else
    _bad "一个都没有：音量键与 OSD 不可用"
  fi
}

doctor_session() {
  printf '\n会话（systemd user）\n'
  if systemctl --user show-environment 2> /dev/null | grep -q '^DISPLAY='; then
    _ok "user 环境里有 DISPLAY"
  else
    _bad "user 环境里没有 DISPLAY：session / 屏保 / sxhkd 会空转"
    printf '     修法：会话启动脚本里 `systemctl --user import-environment DISPLAY XAUTHORITY`\n'
  fi
  local linger unit state result
  linger="$(loginctl show-user "$(id -un)" -p Linger --value 2> /dev/null || printf 'no')"
  for unit in omakase-session.service omakase-session-watch.service omakase-screensaver.service omakase-sxhkd.service; do
    if [ "$unit" = omakase-session-watch.service ] && [ "$linger" != yes ]; then
      _ok "$unit（linger=no，不需要）"
      continue
    fi
    state="$(_unit_field "$unit" ActiveState)"
    if [ "$state" = active ]; then
      _ok "$unit"
      continue
    fi
    result="$(_unit_field "$unit" Result)"
    # 屏保服务在别人服务时自行退出（exec-condition 或被 gate 拦下后 exit 0），不算失败
    if [ "$unit" = omakase-screensaver.service ] &&
      { [ "$result" = exec-condition ] || [ "$result" = success ]; }; then
      _note "$unit（已让位给系统屏保）"
      continue
    fi
    _bad "$unit（${state:-not-found}${result:+，上次结果 $result}）"
    printf '     systemctl --user status %s / journalctl --user -u %s\n' "$unit" "$unit"
  done
}

doctor_artifacts() {
  local state_home sig current
  state_home="$(path.state_dir)"
  sig="$state_home/render.sig"
  printf '\n生成物\n'
  local rendered_theme=""
  rendered_theme="$(cat "$state_home/render.theme" 2> /dev/null || true)"
  if [ -n "$rendered_theme" ] && ! theme_dir "$rendered_theme" > /dev/null 2>&1; then
    _bad "上次渲染用的主题 $rendered_theme 已不存在（跑一次 omakase ui-theme <主题> 重渲染）"
  fi
  current="$(render_signature "$rendered_theme" || true)"
  if [ -z "$current" ]; then
    _bad "算不出渲染签名（模板目录缺失？检查 $OMAKASE_THEMES_DIR/templates）"
  elif [ ! -f "$sig" ]; then
    _note '还没有渲染记录（跑一次 `omakase ui-theme <主题>` 会留下）'
  elif [ "$(cat "$sig" 2> /dev/null)" = "$current" ]; then
    _ok "生成物与当前模板一致"
  else
    local theme
    theme="$(cat "$state_home/theme/current" 2> /dev/null || printf '<当前主题>')"
    _bad "生成物来自旧模板/旧版本，跑一次 omakase ui-theme ${theme:-<主题>} 刷新"
  fi
}

doctor_themes() {
  local -a names=()
  mapfile -t names < <(theme_names)
  local repo_count user_count overrides name dir missing
  repo_count="$(find "$COLORS_DIR" -mindepth 2 -maxdepth 2 -name colors.toml 2> /dev/null | wc -l || true)"
  user_count="$(find "$THEMES_USER_DIR/colors" -mindepth 2 -maxdepth 2 -name colors.toml 2> /dev/null | wc -l || true)"
  overrides=0
  for name in "${names[@]}"; do
    # if 而不是 && 链：set -e 下末尾失败会中断整个 doctor
    if [ -d "$COLORS_DIR/$name" ] && [ -d "$THEMES_USER_DIR/colors/$name" ]; then
      overrides=$((overrides + 1))
    fi
  done
  printf '\n主题（%s 个；仓库 %s，用户 %s，同名覆盖 %s）\n' "${#names[@]}" "$repo_count" "$user_count" "$overrides"
  for name in "${names[@]}"; do
    dir="$(theme_dir "$name")" || continue
    case "$dir" in
      "$THEMES_USER_DIR"/*) printf '  %-16s 用户%s\n' "$name" "$([ -f "$THEMES_USER_DIR/colors/$name/preview.jpg" ] || printf '（无 preview.jpg）')" ;;
      *) printf '  %s\n' "$name" ;;
    esac
  done
  # 用户主题少写了键，模板里会留下字面 {{ 变量 }}、渲染直接失败，所以这里先点出来。
  # 参照只用「模板真的引用到的键」：mode 这类只给脚本看的字段不参与比较
  local -a ref_files=("$COLORS_DIR"/*/colors.toml)
  [ -f "${ref_files[0]:-}" ] || {
    _note "仓库里没有调色板，跳过用户主题的缺键检查"
    return 0
  }
  local -a ref_keys=()
  mapfile -t ref_keys < <(
    grep -rhoE '\{\{ [a-z0-9_]+ \}\}' "$TEMPLATES_DIR" "$THEMES_USER_DIR/templates" \
      "$OMAKASE_HOME"/plugins/*/*.tpl "$(path.config_dir)"/plugins/*/*.tpl 2> /dev/null |
      sed 's/[{} ]//g' | sort -u
  )
  local key keys=""
  while IFS= read -r key; do
    for name in "${ref_keys[@]}"; do
      [ "$key" = "$name" ] && {
        keys="${keys:+$keys }$key"
        break
      }
    done
  done < <(grep -hoE '^[[:space:]]*[a-z_]+[[:space:]]*=' "${ref_files[@]}" | tr -d ' =' | sort -u)
  [ -n "$keys" ] || {
    _note "模板里没引用任何颜色键，跳过缺键检查"
    return 0
  }
  for name in "${names[@]}"; do
    dir="$(theme_dir "$name")" || continue
    case "$dir" in "$THEMES_USER_DIR"/*) ;; *) continue ;; esac
    missing="$(comm -23 <(printf '%s\n' "$keys" | tr ' ' '\n' | sort -u) \
      <(grep -oE '^[[:space:]]*[a-z_]+[[:space:]]*=' "$dir/colors.toml" 2> /dev/null | tr -d ' =' | sort -u) | paste -sd' ')"
    [ -z "$missing" ] || _bad "用户主题 $name 缺键：$missing"
  done
  return 0
}

doctor_toggles() {
  local id dir fp name bin requires any=0 rc
  printf '\n开关\n'
  while IFS=$'\t' read -r id dir fp name bin requires; do
    [ -x "$dir/toggle" ] || continue
    any=1
    # requires 是插件脚本，卡死的插件不能把体检一起拖住
    rc=0
    plugin_toggle_requires "$dir" || rc=$?
    case "$rc" in
      124)
        printf '  %-20s %s：requires 超时（>%ss；应只返回依赖清单，不做探测）\n' "$id" "$name" "$_PLUGIN_TOGGLE_TIMEOUT"
        continue
        ;;
      0) ;;
      *)
        printf '  %-20s %s：requires 跑不通\n' "$id" "$name"
        continue
        ;;
    esac
    if plugin_deps_missing "$_PLUGIN_TOGGLE_REQUIRES_OUT"; then
      printf '  %-20s %s：%s\n' "$id" "$name" "$(doctor_mark "$(doctor_plugin_toggle_state "$id")")"
    else
      printf '  %-20s %s：缺 %s\n' "$id" "$name" "$_PLUGIN_MISSING"
    fi
  done < <(doctor_plugin_scan)
  [ "$any" = 1 ] || printf '  （无）\n'
}

doctor() {
  doctor_paths
  doctor_config
  doctor_deps
  doctor_backends
  doctor_session
  doctor_render_conf
  doctor_plugins
  doctor_state
  doctor_runtime
  doctor_wiring
  doctor_wallpaper
  doctor_screensaver
  doctor_artifacts
  doctor_themes
  doctor_toggles
}

_register() {
  args.name "omakase doctor"
  args.init "体检与依赖清单"
  args.add_subcommand deps "依赖清单：一行一包「<包名>\t<分节>\t<present|missing>」，--missing 只列缺的" deps_cli
  args.add_subcommand artifacts "产物清单：本项目会写入的文件（一行一个绝对路径）" artifacts_cli
}

# EXIT trap 在 main 返回之后才跑，那时函数局部变量已经没了，所以用全局
_doctor_log=""

main() {
  _register
  args.process "$@"

  # 没给子命令：跑体检。边跑边打（依赖探测、systemctl 不缓冲），退出码从落盘输出里判
  local rc=0
  render_config_load
  _doctor_log="$(mktemp)"
  trap 'rm -f "$_doctor_log"' EXIT
  doctor 2>&1 | tee "$_doctor_log"
  grep -q '✗' "$_doctor_log" && rc=1
  return "$rc"
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  set -euo pipefail
  main "$@"
fi
