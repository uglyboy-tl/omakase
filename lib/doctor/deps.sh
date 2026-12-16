#!/usr/bin/env bash
# doctor/deps.sh - 依赖清单：解析 deps.txt、探测命令/模块/动态库、deps 子命令

import core/args doctor/report

# "<分节>\t<包名>\t<检查方式>\t<说明>"；检查方式为 cmd:<命令> 或 py:<模块> 或 lib:<库名>，默认同包名
_deps_entries() {
  local deps_file="$OMAKASE_HOME/deps.txt"
  [ -f "$deps_file" ] || return 0
  awk '
    function marker(c, kind,   m) {
      m = "\\[" kind ":[[:space:]]*[^]]+\\]"
      if (match(c, m)) {
        m = substr(c, RSTART, RLENGTH)
        sub("^\\[" kind ":[[:space:]]*", "", m)
        sub(/\]$/, "", m)
        return m
      }
      return ""
    }
    /^# ===== / {
      section = $0
      sub(/^# ===== /, "", section)
      sub(/ =====.*/, "", section)
      next
    }
    /^[[:space:]]*$/ { next }
    /^#/ { next }
    {
      pkg = $1
      comment = substr($0, length(pkg) + 1)
      check = pkg
      if ((m = marker(comment, "cmd")) != "") check = "cmd:" m
      else if ((m = marker(comment, "py")) != "") check = "py:" m
      else if ((m = marker(comment, "lib")) != "") check = "lib:" m
      gsub(/\[cmd:[^]]*\]/, "", comment)
      gsub(/\[py:[^]]*\]/, "", comment)
      gsub(/\[lib:[^]]*\]/, "", comment)
      sub(/^[[:space:]]*#[[:space:]]*/, "", comment)
      sub(/[[:space:]]+$/, "", comment)
      printf "%s\t%s\t%s\t%s\n", section, pkg, check, comment
    }
  ' "$deps_file"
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
    lib:*)
      spec="${1#lib:}"
      case "$spec" in '' | *[!A-Za-z0-9_.]*) return 1 ;; esac
      python3 -c "import ctypes; ctypes.CDLL('lib$spec.so.1')" > /dev/null 2>&1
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
      _report_section "${titles[$section]:-$section}"
      cur="$section"
    fi
    if _dep_present "$check"; then
      _ok "$pkg"
      continue
    fi
    case "$section" in
      core) _bad "$pkg（缺）：$desc" "用系统包管理器安装 $pkg（检查项：$check）" ;;
      theme) _note "$pkg（未装，主题会跳过它）" ;;
      *) _note "$pkg（未装）：$desc" ;;
    esac
  done < <(_deps_entries)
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
