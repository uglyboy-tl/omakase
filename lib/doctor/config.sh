#!/usr/bin/env bash
# doctor/config.sh - 配置自省与体检：键枚举、重复键、默认值、生效值检查
# 只给 `omakase doctor` 用，所以不放在 config.sh（读取链路）里。

import config/engine sys/backend sys/font doctor/report

_doctor_backend_checks() { # 所有带后端域的组件统一走 doctor 协议的 check 行
  local component _ key kind level msg fix
  while IFS='|' read -r component _ key; do
    while IFS=$'\t' read -r kind level msg fix; do
      [ "$kind" = check ] || continue
      case "$level" in
        ok) doctor_ok "backend:$component" "$msg" ;;
        note) doctor_note "backend:$component" "$msg" "$fix" ;;
        bad) doctor_bad "backend:$component" "$msg" "${fix:-改 $key 配置（omakase sys-backend --list $component 查看）}" ;;
      esac
    done < <(sys_backend_call "$component" doctor)
  done < <(sys_backend_components)
}

# 空白行或注释行（允许行首空白）：配置默认值与 local.conf 都认
_doctor_is_comment() {
  local line="$1"
  line="${line#"${line%%[![:space:]]*}"}"
  case "$line" in '' | '#'*) return 0 ;; esac
  return 1
}

_doctor_plugin_defaults_files() {
  local d
  local -a repo=() user=()
  _config_plugin_defaults_files repo user
  for d in "${repo[@]}" "${user[@]}"; do
    [ -f "$d" ] && printf '%s\n' "$d"
  done
}

_doctor_config_defaults_files() {
  local d
  printf '%s\n' "$OMAKASE_CONF_DEFAULTS_FILE"
  while IFS= read -r d; do printf '%s\n' "$d"; done < <(_doctor_plugin_defaults_files)
}

doctor_conf_keys() {
  local f
  local -a files=()
  mapfile -t files < <(_doctor_config_defaults_files)
  declare -A seen=()
  for f in "${files[@]}"; do
    [ -f "$f" ] || continue
    while IFS= read -r key; do
      [ -n "$key" ] || continue
      [ -n "${seen[$key]:-}" ] && continue
      seen["$key"]=1
      printf '%s\n' "$key"
    done < <(grep -vE '^[[:space:]]*(#|$)' "$f" | cut -d= -f1 | sed 's/[[:space:]]*$//')
  done
}

# 同一层内被重复声明的 key；跨层（用户覆盖仓库）是设计上允许的，不算问题。
doctor_conf_duplicate_keys() {
  local d
  local -a repo=() user=() files=()
  _config_plugin_defaults_files repo user
  local layer
  for layer in repo user; do
    if [ "$layer" = repo ]; then files=("${repo[@]}"); else files=("${user[@]}"); fi
    for d in "${files[@]}"; do
      [ -f "$d" ] || continue
      grep -vE '^[[:space:]]*(#|$)' "$d" | cut -d= -f1 | sed 's/[[:space:]]//g' || true
    done | sort | uniq -d
  done | sort -u
}

# 默认值文件里格式不对的行：运行时 _config_load 会静默跳过，只有 doctor 会点名
doctor_conf_bad_defaults() {
  local f line key clean
  local -a files=()
  mapfile -t files < <(_doctor_config_defaults_files)
  for f in "${files[@]}"; do
    [ -f "$f" ] || continue
    while IFS= read -r line; do
      if _doctor_is_comment "$line"; then continue; fi
      case "$line" in
        *=*) ;;
        *)
          printf '%s：缺少 =：%s\n' "$(_shrink_path "$f")" "$line"
          continue
          ;;
      esac
      key="${line%%=*}"
      clean="${key//[[:space:]]/}"
      [[ $clean =~ ^[a-z][a-z0-9_]*$ ]] ||
        printf '%s：key 不合法的行：%s\n' "$(_shrink_path "$f")" "$line"
    done < "$f"
  done
}

# 某个 key 的默认值（只看 defaults，不看 local.conf），后面的文件覆盖前面的。
doctor_conf_default() {
  local key="$1" f line k found=""
  local -a files=()
  mapfile -t files < <(_doctor_config_defaults_files)
  for f in "${files[@]}"; do
    [ -f "$f" ] || continue
    while IFS= read -r line; do
      if _doctor_is_comment "$line"; then continue; fi
      k="${line%%=*}"
      k="${k//[[:space:]]/}"
      [ "$k" = "$key" ] || continue
      found="${line#*=}"
      found="${found#"${found%%[![:space:]]*}"}"
      found="${found%"${found##*[![:space:]]}"}"
      case "$found" in
        \"*\")
          found="${found#\"}"
          found="${found%\"}"
          ;;
        \'*\')
          found="${found#\'}"
          found="${found%\'}"
          ;;
      esac
    done < "$f"
  done
  printf '%s' "$found"
}

# <值>：没有落在引号外/未转义的空格；用 shell 写法判断而不是只看首尾引号
_doctor_conf_value_ok() {
  local value="$1" i ch quote="" escaped=0
  for ((i = 0; i < ${#value}; i++)); do
    ch="${value:i:1}"
    if [ "$escaped" = 1 ]; then
      escaped=0
      continue
    fi
    if [ "$ch" = '\' ] && [ "$quote" != "'" ]; then
      escaped=1
      continue
    fi
    case "$ch" in
      \" | \')
        if [ -z "$quote" ]; then
          quote="$ch"
        elif [ "$quote" = "$ch" ]; then
          quote=""
        fi
        ;;
      [[:space:]]) [ -n "$quote" ] || return 1 ;;
    esac
  done
  return 0
}

# 本地配置：能解析、不写没声明的 key
doctor_config_file() {
  doctor_report_section config '配置（生效值；`*` = 被本地配置覆盖）'
  if [ ! -f "$OMAKASE_CONF_LOCAL_FILE" ]; then
    doctor_ok config:file "  本地配置 未创建（$(_shrink_path "$OMAKASE_CONF_LOCAL_FILE")）"
    return 0
  fi
  doctor_ok config:file "  本地配置 $(_shrink_path "$OMAKASE_CONF_LOCAL_FILE")"
  local -A known=()
  local line key
  while IFS= read -r key; do known["$key"]=1; done < <(doctor_conf_keys)
  while IFS= read -r line; do
    if _doctor_is_comment "$line"; then continue; fi
    case "$line" in
      *=*) ;;
      *)
        doctor_bad config:syntax "本地配置这一行没有 \`=\`：$line" "改成 key=value（含空格的值加引号）或删掉这一行"
        continue
        ;;
    esac
    key="${line%%=*}"
    key="${key//[[:space:]]/}"
    if [ -z "${known[$key]:-}" ]; then
      if [ "$key" = osd_backend ]; then
        doctor_bad "config:$key" "本地配置里旧 key：osd_backend（已改名 notify_backend，不会生效）" "把 osd_backend 改成 notify_backend（值保留或写 auto）"
      else
        doctor_bad "config:$key" "本地配置里未知 key：$key（不会生效）" "删掉这行；可用键见 defaults/default.conf 与插件 defaults.conf"
      fi
    fi
    # 值含未转义空格却没加引号：source 时会被当成「赋值 + 命令」，整行静默失效
    _doctor_conf_value_ok "${line#*=}" ||
      doctor_bad "config:$key" "本地配置的值含空格但没加引号（整行不会生效）：$line" '把值包进双引号，如 key="a b"'
  done < "$OMAKASE_CONF_LOCAL_FILE"
}

# 数字与枚举：后端值有效性/可用性统一问 sys 组件协议
doctor_config_values() {
  local key value bad dup f out
  local -a conf_files=()
  mapfile -t conf_files < <(_doctor_config_defaults_files)
  if [ -f "$OMAKASE_CONF_LOCAL_FILE" ]; then
    conf_files+=("$OMAKASE_CONF_LOCAL_FILE")
  fi
  for f in "${conf_files[@]}"; do
    [ -f "$f" ] || continue
    if ! out="$(bash -n "$f" 2>&1)"; then
      doctor_bad config:syntax "配置语法错误：$(_shrink_path "$f")：$out" "按 bash -n 报的位置修正语法后重跑 omakase doctor"
    fi
  done
  while IFS= read -r key; do
    case "$(doctor_conf_default "$key")" in '' | *[!0-9]*) continue ;; esac
    omakase_conf_var value "$key" ""
    [ -n "$value" ] || continue
    case "$value" in *[!0-9]*) doctor_bad "config:$key" "$key 不是数字：$value" "改成非负整数，或删掉这行用默认值" ;; esac
  done < <(doctor_conf_keys)

  while IFS= read -r bad; do
    [ -n "$bad" ] && doctor_bad config:defaults "默认配置行格式错：$bad" "改回 key=value；仓库/插件自带的交由插件作者修，用户覆盖只写 local.conf"
  done < <(doctor_conf_bad_defaults)

  while IFS= read -r dup; do
    [ -n "$dup" ] && doctor_bad "config:$dup" "$dup 被多个 defaults 文件重复声明（后者覆盖前者）" "只保留一处声明，删掉重复的 defaults 行"
  done < <(doctor_conf_duplicate_keys)

  _doctor_backend_checks

  # 路径类：留空用内置默认，写了就必须可读
  local dir
  omakase_conf_var dir screenshot_dir ""
  if [ -n "$dir" ] && { [ ! -d "$dir" ] || [ ! -r "$dir" ]; }; then
    doctor_bad config:screenshot_dir "screenshot_dir 指向的目录不存在或不可读：$dir" "mkdir -p \"$dir\"，或改 screenshot_dir 指向可读目录/留空用默认"
  fi

  # 字体一个都没装时界面会回退到系统默认，用户不会收到任何提示
  local -a fonts=()
  mapfile -t fonts < <(
    local fam="" nf=""
    omakase_conf_var fam ui_font_family ""
    printf '%s\n' "$fam"
    omakase_conf_var nf nerd_font ""
    printf '%s\n' "$nf"
    omakase_conf_list mono_font_fallback
  )
  if ! sys_font_available; then
    doctor_note config:fonts "缺字体工具（fontconfig），跳过字体检查"
    return 0
  fi
  local font found=0
  for font in "${fonts[@]}"; do
    [ -n "$font" ] || continue
    if sys_font_installed "$font"; then
      found=1
      break
    fi
  done
  [ "$found" = 1 ] || doctor_bad config:fonts "ui_font_family / nerd_font / mono_font_fallback 里的字体一个都没装" "用包管理器装一个候选字体，或把 ui_font_family 改成 fc-list 里已有的字体"
}

doctor_config_dump() {
  local key value mark line
  while IFS= read -r key; do
    [ -n "$key" ] || continue
    omakase_conf_var value "$key"
    if grep -qE "^[[:space:]]*${key}=" "$OMAKASE_CONF_LOCAL_FILE" 2> /dev/null; then mark=" *"; else mark=""; fi
    printf -v line '  %-24s %s%s' "$key" "${value:-（空）}" "$mark"
    doctor_ok "config:$key" "$line"
  done < <(doctor_conf_keys)
}

doctor_config() {
  doctor_config_file
  doctor_config_values
  doctor_config_dump
}
