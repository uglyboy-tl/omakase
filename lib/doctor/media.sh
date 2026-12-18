#!/usr/bin/env bash
# doctor/media.sh - 壁纸 / 屏保

import doctor/report doctor/env doctor/deps config ui-wallpaper api/power/screensaver

# 预设依赖的命令；缺了返回命令名（供 doctor 报缺项），不缺返回 0
_wallpaper_preset_missing_cmd() { # <预设名>
  local preset="$1" spec show
  spec="$(deps_owner_spec "wallpaper/$preset" || true)"
  [ -n "$spec" ] || spec="cmd:$preset"
  requires_spec_present "$spec" && return 0
  show="$(requires_spec_display "$spec")"
  printf '%s' "${show//|//}"
  return 1
}

doctor_wallpaper() {
  local style st miss
  _report_section 壁纸
  style="$(wallpaper_current 2> /dev/null || true)"
  if [ -n "$style" ] && wallpaper_validate "$style"; then
    if _wallpaper_image "$_WALLPAPER_STYLE_DIR" "$(date +%-H)"; then
      _ok "当前风格：$style"
    else
      _bad "当前风格 $style 里没有可用图片（需要 0.jpg…23.jpg）" "往风格目录放 0.jpg…23.jpg，或换风格：omakase ui-wallpaper <现有风格>"
    fi
  elif [ -n "$style" ]; then
    _bad "当前风格 $style 不存在（内置与用户风格目录里都没有）" "omakase ui-wallpaper <现有风格>（omakase ui-wallpaper --list 查看）"
  else
    _bad '没有记录风格' 'omakase ui-wallpaper（选一个风格）'
  fi

  local wcmd preset backend=""
  omakase_conf_var wcmd wallpaper_command
  case "$wcmd" in
    @auto)
      backend="$(wallpaper_backend_name 2> /dev/null || true)"
      if [ -n "$backend" ]; then
        _ok "投递适配器：@auto（当前解析为 @$backend）"
      else
        _bad "投递适配器 @auto 解析失败" "检查 XDG_CURRENT_DESKTOP/DESKTOP_SESSION，或把 wallpaper_command 写成 @预设 或完整命令"
      fi
      ;;
    @none)
      backend=none
      _ok "投递适配器：@none（不投递，只记风格）"
      ;;
    @*)
      preset="${wcmd#@}"
      if [ -n "${WALLPAPER_PRESETS["$preset"]:-}" ]; then
        backend="$preset"
        _ok "投递适配器：@$preset"
      else
        _bad "投递适配器 @$preset 不存在（可选：${!WALLPAPER_PRESETS[*]}）" "把 wallpaper_command 改成 @${!WALLPAPER_PRESETS[*]} 之一或 @auto"
      fi
      ;;
    *)
      backend=custom
      preset="${wcmd%% *}"
      if [ -x "$preset" ] || command -v "$preset" > /dev/null 2>&1; then
        _ok "投递适配器：$preset"
      else
        _bad "投递适配器命令不存在：$preset" "改成 @预设，或把 wallpaper_command 写成本机存在的命令"
      fi
      ;;
  esac
  if [ -n "$backend" ] && [ "$backend" != custom ] && [ "$backend" != none ]; then
    if miss="$(_wallpaper_preset_missing_cmd "$backend")"; then :; else
      _bad "投递适配器 @$backend 缺命令：$miss" "安装 $miss，或改 wallpaper_command 为别的适配器（omakase ui-wallpaper --help）"
    fi
  fi

  local wp_preset owner wp_spec wp_template wp_cmd wp_ok
  local -a wp_cmds=()
  while IFS= read -r wp_preset; do
    if ! wp_spec="$(deps_owner_spec "wallpaper/$wp_preset" || true)" || [ -z "$wp_spec" ]; then
      _bad "壁纸预设 $wp_preset 缺少 requires 声明" "在 lib/ui-wallpaper.requires.conf 里补一行 wallpaper/$wp_preset"
      continue
    fi
    case "$wp_spec" in
      cmd:*)
        wp_template="${WALLPAPER_PRESETS[$wp_preset]}"
        wp_ok=0
        IFS='|' read -r -a wp_cmds <<< "${wp_spec#cmd:}"
        for wp_cmd in "${wp_cmds[@]}"; do
          [ -n "$wp_cmd" ] || continue
          [[ " $wp_template " == *[![:alnum:]_-]"$wp_cmd"[![:alnum:]_-]* ]] && {
            wp_ok=1
            break
          }
        done
        [ "$wp_ok" = 1 ] ||
          _bad "壁纸预设 $wp_preset 的声明 ${wp_spec#cmd:} 都没出现在命令模板里" "检查 lib/ui-wallpaper.requires.conf 的 wallpaper/$wp_preset 或预设命令模板"
        ;;
    esac
  done < <(printf '%s\n' "${!WALLPAPER_PRESETS[@]}" | sort)
  while IFS=$'\t' read -r owner _; do
    case "$owner" in
      wallpaper/*)
        wp_preset="${owner#wallpaper/}"
        if [ -z "${WALLPAPER_PRESETS[$wp_preset]:-}" ]; then
          _bad "壁纸预设声明 $owner 没有对应预设" "删掉 lib/ui-wallpaper.requires.conf 里的该行，或补上预设命令"
        fi
        ;;
    esac
  done < <(_deps_descriptor_rows)

  if command -v crontab > /dev/null 2>&1; then
    local n
    n="$(crontab -l 2> /dev/null | grep -cF -- 'omakase' || true)"
    if [ "${n:-0}" -gt 0 ]; then
      _bad "crontab 里还有 $n 条 omakase 条目" "crontab -l | grep -v omakase | crontab -"
    fi
  fi

  # 运行期不查图片是否可用（按原则交给 doctor）：这里一次点名没有可用图的风格
  local bad_styles="" wp_style
  while IFS= read -r wp_style; do
    _wallpaper_style_dir "$wp_style" || continue
    _wallpaper_image "$_WALLPAPER_STYLE_DIR" 0 || bad_styles="${bad_styles:+$bad_styles }$wp_style"
  done < <(wallpaper_list)
  [ -z "$bad_styles" ] || _bad "这些风格里没有可用图片：$bad_styles" "往对应风格目录放 0.jpg…23.jpg，或删掉这些风格目录"

  st="$(_unit_field omakase-wallpaper.timer UnitFileState)"
  if [ "$st" = "enabled" ]; then
    _ok "每小时轮换：omakase-wallpaper.timer 已启用"
  else
    _bad "每小时轮换：omakase-wallpaper.timer 未启用（${st:-not-found}）" "systemctl --user enable --now omakase-wallpaper.timer"
    _detail "     systemctl --user enable --now omakase-wallpaper.timer"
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
    _bad "timer 未运行（${st:-inactive}）" "systemctl --user start omakase-wallpaper.timer；systemctl --user status omakase-wallpaper.timer"
  fi

  if [ -z "$backend" ]; then
    :
  elif ! wallpaper_backend_uses_root "$backend"; then
    _note "适配器 $backend 不设根窗口背景，跳过根窗口检查"
  elif [ -z "${DISPLAY:-}" ]; then
    _note "无 DISPLAY，跳过根窗口检查"
  elif xprop -root _XROOTPMAP_ID 2> /dev/null | grep -q 'PIXMAP'; then
    _ok "根窗口有背景"
  else
    _bad "根窗口没有背景" "omakase ui-wallpaper ${style:-<风格>}；仍失败看 logs/session.log 里的 wallpaper_refresh"
  fi
}

# 屏保：只报谁在提供服务；兜底实现自己的检查（画面依赖、图源、锁屏配置）问 sys-screensaver --check
doctor_screensaver() {
  local status msg
  _report_section 屏保
  if ! ss_resolve; then
    _bad "没有屏保服务（xscreensaver 没在跑，名单里的 D-Bus 名字也都没人占）" "安装并启动 xscreensaver，或 systemctl --user start omakase-screensaver.service"
    return 0
  fi
  if [ "$SS_PROVIDER" = xscreensaver ]; then
    _ok "服务：xscreensaver（用户自己跑的）"
    return 0
  fi
  _ok "服务：$SS_BUS"

  # 系统自带屏保（active 的不是我们）不读兜底内部
  if [ "$(_unit_field omakase-screensaver.service ActiveState)" != active ]; then
    return 0
  fi
  while IFS=$'\t' read -r status msg; do
    [ -n "$status" ] || continue
    case "$status" in
      ok) _ok "$msg" ;;
      bad)
        case "$msg" in
          *libXss*) _bad "$msg" "安装 libxss1 并确认 user 会话有 DISPLAY/XAUTHORITY，然后 systemctl --user restart omakase-screensaver.service" ;;
          *图源*) _bad "$msg" "设置 screensaver_dir，或 git submodule update --init，然后 systemctl --user restart omakase-screensaver.service" ;;
          *locker_command*) _bad "$msg" "改 locker_command 为已安装的预设 @名字 或命令，或留空/@none 不用锁屏" ;;
          *) _bad "$msg" "按上述提示修配置，然后 systemctl --user restart omakase-screensaver.service" ;;
        esac
        ;;
      *) _note "$msg" ;;
    esac
  done < <(python3 "$OMAKASE_HOME/lib/sys-screensaver/service.py" --check 2> /dev/null)
}
