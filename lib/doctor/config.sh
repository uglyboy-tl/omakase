#!/usr/bin/env bash
# doctor/config.sh - 配置自省与体检：键枚举、重复键、默认值、生效值检查
# 只给 `omakase doctor` 用，所以不放在 config.sh（读取链路）里。

import config api/notify api/screenshot/api doctor/report

# 空白行或注释行（允许行首空白）：配置默认值与 local.conf 都认
_doctor_is_comment() {
  local line="$1"
  line="${line#"${line%%[![:space:]]*}"}"
  case "$line" in '' | '#'*) return 0 ;; esac
  return 1
}

_doctor_plugin_defaults_files() {
  local d
  for d in "$OMAKASE_PLUGIN_REPO_DIR"/*/defaults.conf "$OMAKASE_PLUGIN_USER_DIR"/*/defaults.conf; do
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
  local layer d
  for layer in "$OMAKASE_PLUGIN_REPO_DIR" "$OMAKASE_PLUGIN_USER_DIR"; do
    [ -d "$layer" ] || continue
    for d in "$layer"/*/defaults.conf; do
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
  _report_section '配置（生效值；`*` = 被本地配置覆盖）'
  if [ ! -f "$OMAKASE_CONF_LOCAL_FILE" ]; then
    _detail "  本地配置 未创建（$(_shrink_path "$OMAKASE_CONF_LOCAL_FILE")）"
    return 0
  fi
  _detail "  本地配置 $(_shrink_path "$OMAKASE_CONF_LOCAL_FILE")"
  local -A known=()
  local line key
  while IFS= read -r key; do known["$key"]=1; done < <(doctor_conf_keys)
  while IFS= read -r line; do
    if _doctor_is_comment "$line"; then continue; fi
    case "$line" in
      *=*) ;;
      *)
        _bad "本地配置这一行没有 \`=\`：$line" "改成 key=value（含空格的值加引号）或删掉这一行"
        continue
        ;;
    esac
    key="${line%%=*}"
    key="${key//[[:space:]]/}"
    [ -n "${known[$key]:-}" ] || _bad "本地配置里未知 key：$key（不会生效）" "删掉这行；可用键见 defaults/default.conf 与插件 defaults.conf"
    # 值含未转义空格却没加引号：source 时会被当成「赋值 + 命令」，整行静默失效
    _doctor_conf_value_ok "${line#*=}" ||
      _bad "本地配置的值含空格但没加引号（整行不会生效）：$line" '把值包进双引号，如 key="a b"'
  done < "$OMAKASE_CONF_LOCAL_FILE"
}

# 数字与枚举：可选值来自 api/notify 的 osd_backend_names，加后端不用改这里
doctor_config_values() {
  local key value osd_backends screenshot_tools tool screenshot_ok bad dup f out
  local -a conf_files=()
  mapfile -t conf_files < <(_doctor_config_defaults_files)
  if [ -f "$OMAKASE_CONF_LOCAL_FILE" ]; then
    conf_files+=("$OMAKASE_CONF_LOCAL_FILE")
  fi
  for f in "${conf_files[@]}"; do
    [ -f "$f" ] || continue
    if ! out="$(bash -n "$f" 2>&1)"; then
      _bad "配置语法错误：$(_shrink_path "$f")：$out" "按 bash -n 报的位置修正语法后重跑 omakase doctor"
    fi
  done
  while IFS= read -r key; do
    case "$(doctor_conf_default "$key")" in '' | *[!0-9]*) continue ;; esac
    omakase_conf_var value "$key" ""
    [ -n "$value" ] || continue
    case "$value" in *[!0-9]*) _bad "$key 不是数字：$value" "改成非负整数，或删掉这行用默认值" ;; esac
  done < <(doctor_conf_keys)

  while IFS= read -r bad; do
    [ -n "$bad" ] && _bad "默认配置行格式错：$bad" "改回 key=value；仓库/插件自带的交由插件作者修，用户覆盖只写 local.conf"
  done < <(doctor_conf_bad_defaults)

  while IFS= read -r dup; do
    [ -n "$dup" ] && _bad "$dup 被多个 defaults 文件重复声明（后者覆盖前者）" "只保留一处声明，删掉重复的 defaults 行"
  done < <(doctor_conf_duplicate_keys)

  osd_backends="$(osd_backend_names | tr '\n' ' ')"
  omakase_conf_var value osd ""
  if [ -z "$value" ]; then
    _bad "osd 被置空（删掉这一行用默认值）" "删掉 local.conf 里的 osd= 行，或设成 ${osd_backends% }"
  else
    case " $osd_backends " in
      *" $value "*) ;;
      *) _bad "osd 只能是 ${osd_backends% }：$value" "改成：${osd_backends% }" ;;
    esac
  fi

  screenshot_tools="$(screenshot_tool_names | tr '\n' ' ')"
  omakase_conf_var tool screenshot_tool builtin
  screenshot_ok=0
  case " $screenshot_tools " in
    *" $tool "*) screenshot_ok=1 ;;
  esac
  if [ "$screenshot_ok" = 0 ]; then
    _bad "screenshot_tool 只能是 ${screenshot_tools% }：$tool" "改成：${screenshot_tools% }"
  elif [ "$tool" != builtin ] && ! command -v "$tool" > /dev/null 2>&1; then
    _note "screenshot_tool=$tool 未安装，运行时回退内置全屏"
  fi

  # 路径类：留空用内置默认，写了就必须可读
  local dir
  omakase_conf_var dir screenshot_dir ""
  if [ -n "$dir" ] && { [ ! -d "$dir" ] || [ ! -r "$dir" ]; }; then
    _bad "screenshot_dir 指向的目录不存在或不可读：$dir" "mkdir -p \"$dir\"，或改 screenshot_dir 指向可读目录/留空用默认"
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
  if ! command -v fc-list > /dev/null 2>&1; then
    _note "缺 fc-list（fontconfig），跳过字体检查"
    return 0
  fi
  local font found=0 installed
  installed="$(fc-list -f '%{family[0]}\n' 2> /dev/null || true)"
  for font in "${fonts[@]}"; do
    [ -n "$font" ] || continue
    # generic family 是别名，fc-list 里不会出现，不能当成「没装」
    case "$font" in sans | sans-serif | serif | monospace | system-ui) found=1 && break ;; esac
    if printf '%s\n' "$installed" | grep -Fxq -- "$font"; then
      found=1
      break
    fi
  done
  [ "$found" = 1 ] || _bad "ui_font_family / nerd_font / mono_font_fallback 里的字体一个都没装" "用包管理器装一个候选字体，或把 ui_font_family 改成 fc-list 里已有的字体"
}

doctor_config_dump() {
  local key value mark line
  while IFS= read -r key; do
    [ -n "$key" ] || continue
    omakase_conf_var value "$key"
    if grep -qE "^[[:space:]]*${key}=" "$OMAKASE_CONF_LOCAL_FILE" 2> /dev/null; then mark=" *"; else mark=""; fi
    printf -v line '  %-24s %s%s' "$key" "${value:-（空）}" "$mark"
    _detail "$line"
  done < <(doctor_conf_keys)
}

doctor_config() {
  doctor_config_file
  doctor_config_values
  doctor_config_dump
}
