#!/usr/bin/env bash
# format.sh - 格式化改过的文件。入口是 `tests/run format [--check] [文件…]`。
#
# 默认只碰「这次改过的」（git diff + 未跟踪），一次重排整个仓库会产生几十个文件的纯空白 diff。
# 例外：lib/core/ 是 bashlet 上游的逐字拷贝，永远不格式化。
#
# 参数固定为 `-i 2 -ci -sr -ln bash`：shfmt 会把关联数组下标里的 `/` 与 `-` 当运算符加空格
# （`[$id/name]` → `[$id / name]`），查表 key 因此改变；写带引号的下标 `${a["$id/name"]}` 它就不会动。

fmt_root() { cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd; }

# 本次改动涉及的文件：已修改/新增（含未跟踪），排除已删除
fmt_changed_files() {
  {
    git diff --name-only --diff-filter=ACMR HEAD
    git ls-files --others --exclude-standard
  } | sort -u
}

fmt_is_shell() { # <文件>
  local first path
  # 归一化后再判：传绝对路径时也要挡住 lib/core（上游逐字拷贝，任何时候都不格式化）
  path="$(realpath -m -- "$1" 2> /dev/null || printf '%s' "$1")"
  case "$path" in
    */lib/core/*) return 1 ;;
    *.sh) return 0 ;;
  esac
  [ -f "$1" ] || return 1
  IFS= read -r first < "$1" 2> /dev/null || return 1
  [[ $first =~ ^#!.*(bash|/sh)$ ]]
}

fmt_is_python() { [[ $1 == *.py ]] && [ -f "$1" ]; }

# ruff 只从环境里取：.venv 优先（版本与 CI/IDE 一致），其次 PATH
fmt_ruff() {
  if [ -x "$(fmt_root)/.venv/bin/ruff" ]; then
    printf '%s' "$(fmt_root)/.venv/bin/ruff"
  elif command -v ruff > /dev/null 2>&1; then
    printf 'ruff'
  fi
}

# <check|write> [文件…]
fmt_run() {
  local mode="$1" root ruff f
  shift
  root="$(fmt_root)"
  cd "$root" || return 1

  local -a targets=()
  if [ "$#" -gt 0 ]; then
    targets=("$@")
  else
    mapfile -t targets < <(fmt_changed_files)
  fi

  local -a shells=() pys=()
  for f in "${targets[@]}"; do
    fmt_is_shell "$f" && shells+=("$f")
    fmt_is_python "$f" && pys+=("$f")
  done

  if [ "${#shells[@]}" -eq 0 ] && [ "${#pys[@]}" -eq 0 ]; then
    printf '没有需要格式化的文件（改了哪些文件就用 git status 看）\n'
    return 0
  fi

  local fail=0
  if [ "${#shells[@]}" -gt 0 ]; then
    if ! command -v shfmt > /dev/null 2>&1; then
      printf '跳过 shfmt（未安装）：%s\n' "${shells[*]}" >&2
    elif [ "$mode" = check ]; then
      shfmt -d -i 2 -ci -sr -ln bash "${shells[@]}" || fail=1
    else
      shfmt -w -i 2 -ci -sr -ln bash "${shells[@]}" || fail=1
      printf '已格式化 %d 个 shell 文件\n' "${#shells[@]}"
    fi
  fi

  if [ "${#pys[@]}" -gt 0 ]; then
    ruff="$(fmt_ruff)"
    if [ -z "$ruff" ]; then
      printf '跳过 ruff（没装：uv pip install -r tests/requirements-dev.txt）：%s\n' "${pys[*]}" >&2
    elif [ "$mode" = check ]; then
      $ruff format --check "${pys[@]}" || fail=1
    else
      $ruff format "${pys[@]}" || fail=1
      $ruff check --fix "${pys[@]}" || fail=1
      printf '已格式化 %d 个 python 文件\n' "${#pys[@]}"
    fi
  fi

  return "$fail"
}
