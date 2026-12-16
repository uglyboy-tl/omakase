#!/usr/bin/env bash
# shellcheck disable=SC2034  # REQUIRES_* 输出变量由调用方读取
# requires.sh - 依赖声明解析 + 通用探测 + 功能启用判定（组件 / 插件 / doctor 共用）

# 描述文件约定与路径映射：运行时自解析（source → descriptor）和 doctor 收集（descriptor → sources）共用
requires_descriptor_files() {
  find "$OMAKASE_HOME/lib" -type f \( -name 'requires.conf' -o -name '*.requires.conf' \) 2> /dev/null | sort
}

requires_descriptor_component() { # <描述文件>：相对 lib 的组件名；核心基线为 core
  local f="$1" rel
  [ "$f" = "$OMAKASE_HOME/lib/requires.conf" ] && {
    printf 'core\n'
    return 0
  }
  rel="${f#"$OMAKASE_HOME"/}"
  rel="${rel#lib/}"
  case "$rel" in
    *.requires.conf) printf '%s\n' "${rel%.requires.conf}" ;;
    */requires.conf) printf '%s\n' "${rel%/requires.conf}" ;;
  esac
}

requires_descriptor_sources() { # <描述文件>：对应源码文件，一行一个
  local f="$1" dir base s
  [ "${f##*/}" = requires.conf ] || {
    base="${f%.requires.conf}"
    for s in "$base.sh" "$base.py"; do
      [ -f "$s" ] && printf '%s\n' "$s"
    done
    return 0
  }
  dir="${f%/*}"
  find "$dir" -maxdepth 3 -type f \( -name '*.sh' -o -name '*.py' \) 2> /dev/null | sort
}

requires_descriptor_for_source() { # <源码文件>：结果写 _REQUIRES_SELF_FILE / _REQUIRES_SELF_OWNER
  local src="$1" root base dir rel
  [ -n "$src" ] || return 1
  root="${OMAKASE_HOME%/}/lib/"
  base="${src%.*}"
  if [ -f "$base.requires.conf" ]; then
    _REQUIRES_SELF_FILE="$base.requires.conf"
    rel="${src#"$root"}"
    _REQUIRES_SELF_OWNER="${rel%.*}"
    return 0
  fi
  dir="${src%/*}"
  [ -f "$dir/requires.conf" ] || return 1
  _REQUIRES_SELF_FILE="$dir/requires.conf"
  rel="${dir#"$root"}"
  _REQUIRES_SELF_OWNER="$rel"
}

requires_rows() { # <文件> [组件]
  local file="$1" want="${2:-}" owner level spec label
  [ -f "$file" ] || return 0
  while IFS=$'\t' read -r owner level spec label || [ -n "$owner" ]; do
    owner="${owner#"${owner%%[![:space:]]*}"}"
    case "$owner" in '' | '#'*) continue ;; esac
    [ -n "$level" ] && [ -n "$spec" ] || continue
    [ -n "$label" ] || label="$spec"
    if [ -n "$want" ] && [ "$owner" != "$want" ]; then continue; fi
    printf '%s\t%s\t%s\t%s\n' "$owner" "$level" "$spec" "$label"
  done < "$file"
}

# 检查项：cmd:命令[|备选...] / py:模块 / lib:库名（可带 .so.N）/ 裸命令；成功时打印命中项
requires_spec_resolve() { # <检查项>
  local spec="$1" candidate
  local -a candidates=()
  case "$spec" in
    cmd:*)
      spec="${spec#cmd:}"
      if [[ $spec != *'|'* ]]; then
        command -v "$spec" > /dev/null 2>&1 || return 1
        printf '%s\n' "$spec"
        return 0
      fi
      IFS='|' read -r -a candidates <<< "$spec"
      for candidate in "${candidates[@]}"; do
        command -v "$candidate" > /dev/null 2>&1 && {
          printf '%s\n' "$candidate"
          return 0
        }
      done
      return 1
      ;;
    py:*)
      spec="${spec#py:}"
      case "$spec" in '' | *[!A-Za-z0-9_.]*) return 1 ;; esac
      python3 -c "import $spec" > /dev/null 2>&1 || return 1
      printf 'python:%s\n' "$spec"
      ;;
    lib:*)
      spec="${spec#lib:}"
      case "$spec" in '' | *[!A-Za-z0-9_.]*) return 1 ;; esac
      candidate="lib$spec"
      [[ $spec == *'.so.'* ]] || candidate="lib$spec.so.1"
      python3 -c 'import ctypes, sys; ctypes.CDLL(sys.argv[1])' "$candidate" > /dev/null 2>&1 || return 1
      printf '%s\n' "$candidate"
      ;;
    *)
      command -v "$spec" > /dev/null 2>&1 || return 1
      printf '%s\n' "$spec"
      ;;
  esac
}

requires_spec_present() { # <检查项>
  requires_spec_resolve "$1" > /dev/null
}

requires_spec_display() { # <检查项>
  case "$1" in
    cmd:*) printf '%s\n' "${1#cmd:}" ;;
    *) printf '%s\n' "$1" ;;
  esac
}

requires_spec_fix() { # <检查项>
  local spec="$1" body
  case "$spec" in
    cmd:*)
      body="${spec#cmd:}"
      if [[ $body == *'|'* ]]; then
        printf '安装提供 %s 任一命令的包（用系统包管理器）' "${body//|/ /}"
      else
        printf '安装提供 %s 的包（用系统包管理器）' "$body"
      fi
      ;;
    py:*)
      body="${spec#py:}"
      printf '安装提供 Python 模块 %s 的包（如 python3-%s）' "$body" "$body"
      ;;
    lib:*)
      body="${spec#lib:}"
      [[ $body == *'.so.'* ]] || body="lib$body.so.1"
      printf '安装提供 %s 的包' "$body"
      ;;
    *) printf '安装 %s（用系统包管理器）' "$spec" ;;
  esac
}

# 校验描述文件格式：一行 4 列 <owner>\t<level>\t<spec>\t<label>
requires_validate_file() { # <文件>
  local file="$1" line_no=0 line owner level spec label
  [ -f "$file" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    line_no=$((line_no + 1))
    owner="${line%%$'\t'*}"
    owner="${owner#"${owner%%[![:space:]]*}"}"
    case "$owner" in '' | '#'*) continue ;; esac
    IFS=$'\t' read -r owner level spec label <<< "$line"
    if [ -z "$owner" ] || [ -z "$level" ] || [ -z "$spec" ] || [ -z "$label" ]; then
      printf '%s:%s\t缺少列（需要 组件/级别/检查项/说明）\n' "$file" "$line_no"
      continue
    fi
    case "$level" in
      bad | note) ;;
      *) printf '%s:%s\t级别只能是 bad 或 note：%s\n' "$file" "$line_no" "$level" ;;
    esac
    case "$spec" in
      cmd:?* | py:?* | lib:?*) ;;
      *) printf '%s:%s\t检查项格式不对：%s\n' "$file" "$line_no" "$spec" ;;
    esac
    if [ "$owner" = core ]; then
      case "$spec" in
        cmd:?*) ;;
        *) printf '%s:%s\tcore 只允许 cmd: 检查项：%s\n' "$file" "$line_no" "$spec" ;;
      esac
    fi
  done < "$file"
}

# 功能启用判定：检查一个组件的描述行，已安装的 cmd 命令按声明顺序放进 REQUIRES_COMMANDS。
#   REQUIRES_MISSING           缺少的必选依赖（bad，功能不可启用）
#   REQUIRES_OPTIONAL_MISSING  缺少的可选依赖（note，功能启用但降级）
# 格式非法由 doctor 的 requires_validate_file 负责；热路径假定已校验，只做最小读取。
# 返回 0 = 可以启用（必选都满足），1 = 不可启用
requires_check() { # <文件> [组件]
  local file="$1" want="${2:-}" owner level spec missing="" optional="" cmd_body cmd available display
  local -a alts=()
  REQUIRES_COMMANDS=()
  REQUIRES_OPTIONAL_COMMANDS=()
  REQUIRES_MISSING=""
  REQUIRES_OPTIONAL_MISSING=""
  [ -f "$file" ] || return 1
  while IFS=$'\t' read -r owner level spec _ || [ -n "$owner" ]; do
    case "$owner" in
      [[:space:]]*) owner="${owner#"${owner%%[![:space:]]*}"}" ;;
    esac
    case "$owner" in '' | '#'*) continue ;; esac
    [ -z "$want" ] || [ "$owner" = "$want" ] || continue
    case "$spec" in
      cmd:*)
        cmd_body="${spec#cmd:}"
        IFS='|' read -r -a alts <<< "$cmd_body"
        available=0
        for cmd in "${alts[@]}"; do
          [ -n "$cmd" ] || continue
          if command -v "$cmd" > /dev/null 2>&1; then
            available=1
            REQUIRES_COMMANDS+=("$cmd")
            [ "$level" = note ] && REQUIRES_OPTIONAL_COMMANDS+=("$cmd")
          fi
        done
        [ "$available" = 1 ] && continue
        display="${cmd_body//|//}"
        ;;
      *)
        requires_spec_present "$spec" && continue
        display="$(requires_spec_display "$spec")"
        ;;
    esac
    if [ "$level" = bad ]; then
      missing="${missing:+$missing }$display"
    else
      optional="${optional:+$optional }$display"
    fi
  done < "$file"
  REQUIRES_MISSING="$missing"
  REQUIRES_OPTIONAL_MISSING="$optional"
  [ -z "$missing" ]
}
# 组件自解析：按调用者源文件找对应描述文件
requires_check_self() { # 检查调用方组件自己的 requires 声明
  local src="${BASH_SOURCE[1]:-}"
  requires_descriptor_for_source "$src" || {
    REQUIRES_COMMANDS=()
    REQUIRES_OPTIONAL_COMMANDS=()
    REQUIRES_MISSING="requires 描述文件"
    REQUIRES_OPTIONAL_MISSING=""
    return 1
  }
  requires_check "$_REQUIRES_SELF_FILE" "$_REQUIRES_SELF_OWNER"
}
