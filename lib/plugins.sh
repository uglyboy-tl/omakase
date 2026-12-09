#!/usr/bin/env bash
# plugins.sh - 插件引擎（目录约定见 plugins/README.md）

import core/path
import core/args
import core/console
#
# 插件 = 一个目录 + plugin.conf。实现、bar 模块、键位片段都放在目录里，
# 启用状态只记一个文件，两处装配产物由 plugin_render 生成。

PLUGINS_REPO_DIR="${PLUGINS_REPO_DIR:-${OMAKASE_PLUGIN_REPO_DIR:-$OMAKASE_HOME/plugins}}"
PLUGINS_USER_DIR="${PLUGINS_USER_DIR:-${OMAKASE_PLUGIN_USER_DIR:-$(path.config_dir)/plugins}}"
PLUGINS_CONF="${PLUGINS_CONF:-$(path.config_dir)/plugins.conf}"
PLUGINS_POLYBAR_OUT="${PLUGINS_POLYBAR_OUT:-$(path.config_dir)/polybar/plugins.ini}"
PLUGINS_SXHKD_OUT="${PLUGINS_SXHKD_OUT:-$(path.config_dir)/hooks/plugins.sxhkd}"

# plugin.conf 的解析缓存（plugin_field 的骨干）；目录扫描也只做一次
# 身份是 plugin.conf 里的 id，目录名可以随意改（用户重命名目录不影响插件）
declare -gA _PLUGIN_KV=() _PLUGIN_LOADED_ID=() _PLUGIN_DIR_BY_ID=()
declare -ga _PLUGIN_BAD_DIRS=()
_PLUGIN_SCANNED=0

# id 能用作文件名与命令名：字母数字开头，只含 . _ -；扫描期与校验期共用
plugin_id_valid() { # <id>
  case "$1" in
    '' | *[!A-Za-z0-9._-]* | [!A-Za-z0-9]*) return 1 ;;
  esac
  return 0
}

# 槽位由目录内容决定，不写进 plugin.conf：
#   有 polybar.ini        → bar-widget
#   有非空 bindings.sxhkd → bindings
#   写了 menu_label       → menu
# 声明与事实只留一个来源：文件存在与否就是声明。
plugin_kinds() { # <id>：一行一个
  local dir
  dir="$(plugin_dir "$1")" || return 0
  [ -f "$dir/polybar.ini" ] && printf 'bar-widget\n'
  [ -s "$dir/bindings.sxhkd" ] && printf 'bindings\n'
  [ -n "$(plugin_field "$1" menu_label)" ] && printf 'menu\n'
  return 0
}

plugin_kinds_has() { # <id> <kind>
  local kind
  while IFS= read -r kind; do
    [ "$kind" = "$2" ] && return 0
  done < <(plugin_kinds "$1")
  return 1
}
# key=value 的单一解析入口（去注释、去两端空白、跳过无`=`的行）
_kv_parse() { # <file>
  local line k v
  [ -f "$1" ] || return 1
  while IFS= read -r line; do
    case "$line" in '' | '#'*) continue ;; esac
    case "$line" in *=*) ;; *) continue ;; esac
    k="${line%%=*}"
    k="${k//[[:space:]]/}"
    [ -n "$k" ] || continue
    v="${line#*=}"
    v="${v#"${v%%[![:space:]]*}"}"
    v="${v%"${v##*[![:space:]]}"}"
    printf '%s=%s\n' "$k" "$v"
  done < "$1"
}

# 读某个文件里的单个 key（扫描阶段用：那时还不知道 id，不能走 plugin_dir）
_kv_get() { # <file> <key>
  local kv
  while IFS= read -r kv; do
    [ "${kv%%=*}" = "$2" ] && {
      printf '%s' "${kv#*=}"
      return 0
    }
  done < <(_kv_parse "$1")
  return 1
}

# 扫一遍两个插件目录：用户目录优先，同 id 时先出现的算数
# 有 plugin.conf 但 id 缺失/非法的目录记进 _PLUGIN_BAD_DIRS，由 doctor / plugin list 报出来
plugin_scan() {
  [ "$_PLUGIN_SCANNED" = 1 ] && return 0
  _PLUGIN_SCANNED=1
  local root path id
  for root in "$PLUGINS_USER_DIR" "$PLUGINS_REPO_DIR"; do
    [ -d "$root" ] || continue
    for path in "$root"/*/; do
      [ -f "${path}plugin.conf" ] || continue
      id="$(_kv_get "${path}plugin.conf" id || true)" # 可能合法地取不到（没写 id）
      if [ -z "$id" ]; then
        _PLUGIN_BAD_DIRS+=("${path%/}（plugin.conf 里没有有效 id）")
        continue
      fi
      if ! plugin_id_valid "$id"; then
        _PLUGIN_BAD_DIRS+=("${path%/}（id 只能用字母数字与 . _ -，且不以符号开头：$id）")
        continue
      fi
      [ -n "${_PLUGIN_DIR_BY_ID[$id]:-}" ] && continue
      _PLUGIN_DIR_BY_ID[$id]="${path%/}"
    done
  done
}

plugin_bad_dirs() { # 有声明但没被采纳的插件目录
  plugin_scan
  [ "${#_PLUGIN_BAD_DIRS[@]}" -eq 0 ] || printf '%s\n' "${_PLUGIN_BAD_DIRS[@]}"
}

plugin_ids() {
  plugin_scan
  local id
  for id in "${!_PLUGIN_DIR_BY_ID[@]}"; do printf '%s\n' "$id"; done | sort
}

plugin_dir() { # <id>
  local id="$1"
  [ -n "$id" ] || return 1
  case "$id" in */* | *..*) return 1 ;; esac
  plugin_scan
  [ -n "${_PLUGIN_DIR_BY_ID[$id]:-}" ] || return 1
  printf '%s' "${_PLUGIN_DIR_BY_ID[$id]}"
}

# 随仓库分发、静态装配的第一方插件（用户目录里的同 id 覆盖算第三方）
plugin_first_party() {
  case "$(plugin_dir "$1")" in
    "$PLUGINS_REPO_DIR"/*) return 0 ;;
  esac
  return 1
}

# plugin.conf 很小，一次读进关联数组；同一插件在一个进程里会被问十几次（list/info/validate）
plugin_conf_load() { # <id>：把 key=value 填进 _PLUGIN_KV[id/key]
  local id="$1" file kv
  [ -n "${_PLUGIN_LOADED_ID[$id]:-}" ] && return 0
  file="$(plugin_dir "$id")/plugin.conf" || return 1
  while IFS= read -r kv; do
    _PLUGIN_KV["$id/${kv%%=*}"]="${kv#*=}"
  done < <(_kv_parse "$file")
  _PLUGIN_LOADED_ID[$id]=1
}

plugin_field() { # <id> <key>
  plugin_conf_load "$1" || return 0
  printf '%s' "${_PLUGIN_KV[$1/$2]:-}"
}

plugin_missing_deps() { # <id>：空格分隔的、缺失的依赖组（组内 `a|b` 表示任一即可）
  local group alt missing=""
  for group in $(plugin_field "$1" requires); do
    local found=0
    # shellcheck disable=SC2206  # 依赖组按 | 拆开是这里的本意
    local -a alts=(${group//|/ })
    for alt in "${alts[@]}"; do
      command -v "$alt" >/dev/null 2>&1 && {
        found=1
        break
      }
    done
    [ "$found" = 1 ] || missing="${missing:+$missing }$group"
  done
  printf '%s' "$missing"
}

plugin_enabled_value() {
  local line
  [ -f "$PLUGINS_CONF" ] || return 0
  while IFS= read -r line; do
    case "$line" in '' | '#'*) continue ;; esac
    case "$line" in
      enabled=*)
        printf '%s' "${line#enabled=}"
        return 0
        ;;
    esac
  done < "$PLUGINS_CONF"
}

plugin_enabled() { # <id>
  case " $(plugin_enabled_value) " in
    *" $1 "*) return 0 ;;
  esac
  return 1
}

# 需要拼进生成物的只有第三方：第一方的装配是静态的（modules.ini / conf.d 直接引用）
plugin_merged_ids() {
  local id
  while IFS= read -r id; do
    plugin_first_party "$id" && continue
    plugin_enabled "$id" && printf '%s\n' "$id"
  done < <(plugin_ids)
}

plugin_state() { # bundled | enabled | disabled | blocked | unknown
  local id="$1"
  plugin_dir "$id" >/dev/null || {
    printf 'unknown'
    return 0
  }
  if [ -n "$(plugin_missing_deps "$id")" ]; then
    printf 'blocked'
  elif plugin_first_party "$id"; then
    printf 'bundled'
  elif plugin_enabled "$id"; then
    printf 'enabled'
  else
    printf 'disabled'
  fi
}

plugin_write_enabled() { # <id...>：每个参数一个 id，不靠分词
  local ids="" tmp id
  for id in "$@"; do
    [ -n "$id" ] && ids="${ids:+$ids }$id"
  done
  mkdir -p "$(dirname "$PLUGINS_CONF")" || return 1
  tmp="$(mktemp "$PLUGINS_CONF.XXXXXX")" || return 1
  {
    printf '# omakase 插件启用列表（omakase plugin enable/disable 维护）\n'
    printf 'enabled=%s\n' "$ids"
  } > "$tmp" || {
    rm -f "$tmp"
    return 1
  }
  mv -f "$tmp" "$PLUGINS_CONF"
}

# 校验只检查「目录本身是否自洽」；缺依赖不算非法，只是不可用（见 plugin_state）
plugin_validate() { # <id>：问题一行一条写到 stdout
  local id="$1" dir kind bin link problems=""
  if ! dir="$(plugin_dir "$id")"; then
    printf '找不到插件目录：%s\n' "$id"
    return 1
  fi
  case "$id" in
    omakase*) problems="${problems}id 不能占用保留前缀 omakase：$id"$'\n' ;;
  esac
  plugin_id_valid "$id" ||
    problems="${problems}id 只能用字母数字与 . _ -（且不以符号开头）：$id"$'\n'

  for kind in id name bin; do
    [ -n "$(plugin_field "$1" "$kind")" ] || problems="${problems}缺少必填字段 $kind"$'\n'
  done

  if plugin_kinds_has "$id" bar-widget; then
    grep -q '^\[module/' "$dir/polybar.ini" ||
      problems="${problems}polybar.ini 里没有任何 [module/...] 段落"$'\n'
  fi

  # defaults.conf 是可选的，但写了就必须是 key=value：笔误静默失效比报错难查
  if [ -f "$dir/defaults.conf" ]; then
    local badline
    badline="$(grep -vE '^[[:space:]]*(#|$)' "$dir/defaults.conf" | grep -vE '^[^=]+=' | head -n1)"
    [ -z "$badline" ] ||
      problems="${problems}defaults.conf 里这一行不是 key=value：$badline"$'\n'
  fi

  bin="$(plugin_field "$id" bin)"
  if [ -n "$bin" ]; then
    case "$bin" in
      */* | *..*) problems="${problems}bin 只能是插件目录内的文件名"$'\n' ;;
      *) [ -x "$dir/$bin" ] || problems="${problems}bin 不可执行：$bin"$'\n' ;;
    esac
  fi

  link="$(find "$dir" -name .git -prune -o -type l -print -quit 2>/dev/null)"
  [ -z "$link" ] || problems="${problems}插件目录里不允许出现符号链接：$link"$'\n'

  [ -z "$problems" ] || {
    printf '%s' "$problems"
    return 1
  }
}

plugin_enable() { # <id>
  local id="$1" problems missing ids
  if ! problems="$(plugin_validate "$id")"; then
    printf '%s' "$problems" >&2
    return 1
  fi
  if plugin_first_party "$id"; then
    printf '第一方插件随仓库分发，不单独启用/停用；不想用就把它的键位和 bar 模块从你自己的配置里去掉\n' >&2
    return 1
  fi
  missing="$(plugin_missing_deps "$id")"
  if [ -n "$missing" ]; then
    printf '缺依赖：%s\n' "$missing" >&2
    return 1
  fi
  ids="$(plugin_enabled_value)"
  case " $ids " in
    *" $id "*) ;;
    *) ids="${ids:+$ids }$id" ;;
  esac
  plugin_write_enabled "$ids" || return 1
  plugin_render || return 1
  plugin_reload
}

plugin_disable() { # <id>
  local id="$1" ids kept="" one
  if plugin_first_party "$id"; then
    printf '第一方插件随仓库分发，不单独启用/停用\n' >&2
    return 1
  fi
  ids="$(plugin_enabled_value)"
  for one in $ids; do
    [ "$one" = "$id" ] || kept="${kept:+$kept }$one"
  done
  plugin_write_enabled "$kept" || return 1
  plugin_render || return 1
  plugin_reload
}

# 两处装配产物：polybar 模块片段、sxhkd 键位片段。
# 先写带进程号的 .new，全部成功才替换；任一步失败保留旧文件，不留半套。
plugin_render() {
  local id dir tmp_pb tmp_sx names="" tmp
  # 启用列表只该有第三方：旧版本写进来的第一方 id 在这里顺手清掉
  local raw kept="" one
  raw="$(plugin_enabled_value)"
  for one in $raw; do
    plugin_first_party "$one" && continue
    kept="${kept:+$kept }$one"
  done
  [ "$raw" = "$kept" ] || plugin_write_enabled "$kept"

  tmp_pb="$PLUGINS_POLYBAR_OUT.new.$$"
  tmp_sx="$PLUGINS_SXHKD_OUT.new.$$"
  mkdir -p "$(dirname "$PLUGINS_POLYBAR_OUT")" "$(dirname "$PLUGINS_SXHKD_OUT")" || return 1

  # 一次遍历：收集 id/dir/kinds，顺便拼头行
  local -a merge_ids=() merge_dirs=()
  while IFS= read -r id; do
    [ -n "$id" ] || continue
    dir="$(plugin_dir "$id")" || {
      printf '插件目录不见了：%s\n' "$id" >&2
      return 1
    }
    merge_ids+=("$id")
    merge_dirs+=("$dir")
    names="${names:+$names }$id"
  done <<< "$(plugin_merged_ids)"

  printf '; generated by omakase - 由 omakase plugin 生成，手改会被覆盖\n; 启用：%s\n' "${names:-（无）}" > "$tmp_pb" || {
    rm -f "$tmp_pb" "$tmp_sx"
    return 1
  }
  printf '# generated by omakase - 由 omakase plugin 生成，手改会被覆盖\n# 启用：%s\n' "${names:-（无）}" > "$tmp_sx" || {
    rm -f "$tmp_pb" "$tmp_sx"
    return 1
  }

  local i
  for i in "${!merge_ids[@]}"; do
    id="${merge_ids[$i]}"
    dir="${merge_dirs[$i]}"
    if plugin_kinds_has "$id" bar-widget; then
      { printf '\n; omakase plugin: %s\n' "$id" && cat "$dir/polybar.ini"; } >> "$tmp_pb" || {
        rm -f "$tmp_pb" "$tmp_sx"
        printf '写不出 polybar 片段：%s\n' "$id" >&2
        return 1
      }
    fi
    if plugin_kinds_has "$id" bindings; then
      { printf '\n# omakase plugin: %s\n' "$id" && cat "$dir/bindings.sxhkd"; } >> "$tmp_sx" || {
        rm -f "$tmp_pb" "$tmp_sx"
        printf '写不出键位片段：%s\n' "$id" >&2
        return 1
      }
    fi
  done

  mv -f "$tmp_pb" "$PLUGINS_POLYBAR_OUT" && mv -f "$tmp_sx" "$PLUGINS_SXHKD_OUT"
}

plugin_reload() {
  # 沙盒 / 测试：只写生成物，不拿真实桌面做实验（重启用户的 polybar 与 sxhkd）
  [ "${OMAKASE_DRY_RUN:-0}" = 1 ] && return 0
  if command -v polybar-msg >/dev/null 2>&1 && pgrep -x polybar >/dev/null 2>&1; then
    polybar-msg cmd restart >/dev/null 2>&1 || printf '! polybar 重载失败\n' >&2
  fi
  if command -v systemctl >/dev/null 2>&1 &&
    systemctl --user is-active sxhkd.service >/dev/null 2>&1; then
    systemctl --user restart sxhkd.service >/dev/null 2>&1 || printf '! sxhkd 重载失败\n' >&2
  fi
  return 0
}

plugin_run() { # <id> [参数...]
  local id="$1" dir bin missing
  shift || true
  if ! dir="$(plugin_dir "$id")"; then
    printf '未知插件：%s\n' "$id" >&2
    return 1
  fi
  # 第一方随仓库分发，不受启用列表约束；第三方要显式启用
  if ! plugin_first_party "$id" && ! plugin_enabled "$id"; then
    printf '%s 插件未启用（omakase plugin enable %s）\n' "$id" "$id" >&2
    return 1
  fi
  if missing="$(plugin_missing_deps "$id")" && [ -n "$missing" ]; then
    printf '%s 缺依赖：%s\n' "$id" "$missing" >&2
    return 1
  fi
  # 插件的界面基本都是 rofi：被别的实例占着时先把原因说出来，别静默无事发生
  if declare -F rofi_busy_guard >/dev/null && rofi_busy_guard; then
    return 1
  fi

  bin="$(plugin_field "$id" bin)"
  if [ -z "$bin" ] || [ ! -x "$dir/$bin" ]; then
    printf '%s 没有可执行的实现（bin=%s）\n' "$id" "$bin" >&2
    return 1
  fi
  case "$bin" in # 与 plugin_validate 同一条约束：只能指向插件目录内的文件
    */* | *..*)
      printf '%s 的 bin 不能是路径：%s\n' "$id" "$bin" >&2
      return 1
      ;;
  esac
  exec "$dir/$bin" "$@"
}

# 每个插件目录里存在的某个文件（按覆盖优先级），"<id>\t<绝对路径>" 一行一条。
# 身份用 plugin.conf 的 id；目录名只是位置。setup 要拿 id 给链接命名。
plugin_paths_with_id() { # <文件名>
  local id dir
  while IFS= read -r id; do
    dir="$(plugin_dir "$id")" || continue
    [ -f "$dir/$1" ] && printf '%s\t%s\n' "$id" "$dir/$1"
  done < <(plugin_ids)
}

# 命令别名：plugin.conf 里 `alias=shot`（空格分隔可多个），
# 让 `omakase shot` 这类老命令落回插件，系统侧不必维护插件名单。
plugin_for_alias() { # <词>
  local id a
  while IFS= read -r id; do
    for a in $(plugin_field "$id" alias); do
      [ "$a" = "$1" ] && {
        printf '%s' "$id"
        return 0
      }
    done
  done < <(plugin_ids)
  return 1
}

plugin_menu_ids() { # 声明了 menu 且当前可用的插件（第一方常驻，第三方要求已启用）
  local id
  while IFS= read -r id; do
    plugin_kinds_has "$id" menu || continue
    if plugin_first_party "$id"; then
      [ -z "$(plugin_missing_deps "$id")" ] && printf '%s\n' "$id"
    else
      plugin_enabled "$id" && printf '%s\n' "$id"
    fi
  done < <(plugin_ids)
}

# 生成物里是否已有某个插件的段落（doctor 用）
plugin_wired() { # <id>
  local id="$1"
  if plugin_kinds_has "$id" bar-widget; then
    grep -qx "; omakase plugin: $id" "$PLUGINS_POLYBAR_OUT" 2>/dev/null || return 1
  fi
  if plugin_kinds_has "$id" bindings; then
    grep -qx "# omakase plugin: $id" "$PLUGINS_SXHKD_OUT" 2>/dev/null || return 1
  fi
  return 0
}

# 命令行入口：omakase plugin <动作> [id] [插件参数...]
plugin_cli() { # omakase plugin <动作> [id] [插件参数...]
  # run 之后全是插件自己的参数，原样转交：透传命令的语法就是「剩下的都归被调用方」，
  # 不经过 args，插件才能收到 --status 这类选项
  if [ "${1:-}" = run ]; then
    shift
    plugin_run "${1:-}" "${@:2}"
    return
  fi

  args.init "插件管理"
  args.add_options "ARG" "action" "list / info / enable / disable / render / paths"
  args.add_options "ARG" "target" "插件 id；paths 时为文件名"
  args.add_options "EXAMPLE" "info bluetooth" "展开一个插件的字段"
  args.process "$@"
  # shellcheck disable=SC2155 # nameref 拆两句会变成给目标赋值
  declare -n pos=$(args.args)
  local id
  case "${pos[0]:-list}" in
    list)
      local state deps
      while IFS= read -r id; do
        state="$(plugin_state "$id")"
        deps="$(plugin_missing_deps "$id")"
        printf '%-12s %-8s %s' "$id" "$state" "$(plugin_field "$id" name)"
        [ -n "$deps" ] && printf '（缺 %s）' "$deps"
        case "$(plugin_dir "$id")" in
          "$PLUGINS_USER_DIR"/*) printf '  [覆盖第一方]' ;;
        esac
        printf '\n'
      done < <(plugin_ids)
      # 有声明但没能采纳的目录：不列出来就永远不知道它为何没生效
      local bad
      while IFS= read -r bad; do
        [ -n "$bad" ] && printf '! %s\n' "$bad" >&2
      done < <(plugin_bad_dirs)
      return 0
      ;;
    info)
      id="${pos[1]:-}"
      if ! plugin_dir "$id" >/dev/null; then
        console.stderr "未知插件：${id:-<空>}"
        return 1
      fi
      printf 'id          %s\n' "$id"
      printf '名称        %s\n' "$(plugin_field "$id" name)"
      printf '说明        %s\n' "$(plugin_field "$id" description)"
      printf '状态        %s\n' "$(plugin_state "$id")"
      local kinds modules
      kinds="$(plugin_kinds "$id" | tr '\n' ' ')"
      printf '槽位        %s\n' "${kinds% }"
      if plugin_kinds_has "$id" bar-widget; then
        modules="$(grep -o '^\[module/[^]]*\]' "$(plugin_dir "$id")/polybar.ini" 2>/dev/null |
          sed 's/^\[module\///; s/\]$//' | tr '\n' ' ' || true)"
        printf 'bar 模块    %s\n' "${modules% }"
      fi
      printf '实现        %s\n' "$(plugin_field "$id" bin)"
      printf '依赖        %s\n' "$(plugin_field "$id" requires)"
      local alias_of
      alias_of="$(plugin_field "$id" alias)"
      [ -z "$alias_of" ] || printf '别名        %s\n' "$alias_of"
      printf '目录        %s\n' "$(plugin_dir "$id")"
      local problems
      if problems="$(plugin_validate "$id")"; then
        printf '校验        通过\n'
      else
        printf '校验        有问题\n'
        printf '%s' "$problems" | sed 's/^/            /'
      fi
      ;;
    enable | disable)
      id="${pos[1]:-}"
      if [ -z "$id" ]; then
        console.stderr "用法: omakase plugin ${pos[0]} <id>"
        return 1
      fi
      if [ "${pos[0]}" = enable ]; then
        plugin_enable "$id" || return 1
        printf '已启用 %s\n' "$id"
      else
        plugin_disable "$id" || return 1
        printf '已停用 %s\n' "$id"
      fi
      ;;
    render)
      plugin_render
      ;;
    paths)
      # 安装器用：每个插件目录里存在的某个文件，输出 "id\t路径"（已考虑用户覆盖版）
      [ -n "${pos[1]:-}" ] || {
        console.stderr "用法: omakase plugin paths <文件名>"
        return 1
      }
      plugin_paths_with_id "${pos[1]}"
      ;;
    *)
      console.stderr "用法: omakase plugin {list|info <id>|enable <id>|disable <id>|run <id> [参数…]|render|paths <文件名>}"
      return 1
      ;;
  esac
}
