#!/usr/bin/env bash
# lint.sh - 静态检查的实现。入口是 `tests/run lint`（也可 `tests/run` 一并跑）。
#
# 检查项：bash 语法、shellcheck、shfmt、python 编译、ruff（lint + format）。
# lib/core/ 与 bashlet 上游逐字一致，不参与格式化检查（AGENTS.md 的例外）。

lint_root() { cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd; }

# 按 shebang 发现无扩展名的 shell 脚本；首行用 bash 自己读，不 fork head/grep
lint_shebang_files() {
  local f first
  git ls-files --cached --others --exclude-standard "$@" |
    while IFS= read -r f; do
      [ -f "$f" ] || continue
      IFS= read -r first < "$f" 2> /dev/null || continue
      [[ $first =~ ^#!.*(bash|/sh)$ ]] && printf '%s\n' "$f"
    done
}

lint_shell_scripts() {
  {
    git ls-files --cached --others --exclude-standard '*.sh' 'bin/*' 'menu/*'
    lint_shebang_files 'plugins/**' 'services/**' 'themes/**' 'tests/**'
  } | grep -v '\.py$' | sort -u |
    while IFS= read -r f; do [ -f "$f" ] && printf '%s\n' "$f"; done
}

lint_py_files() {
  git ls-files --cached --others --exclude-standard '*.py' |
    while IFS= read -r f; do [ -f "$f" ] && printf '%s\n' "$f"; done | sort -u
}

# ruff 只从环境里取：.venv 优先（版本与 CI/IDE 一致），其次 PATH
lint_ruff() {
  if [ -x "$(lint_root)/.venv/bin/ruff" ]; then
    printf '%s' "$(lint_root)/.venv/bin/ruff"
  elif command -v ruff > /dev/null 2>&1; then
    printf 'ruff'
  fi
}

lint_run() {
  local fail=0 f root jobs ruff
  local -a scripts pys fmt_targets
  root="$(lint_root)"
  cd "$root" || return 1

  mapfile -t scripts < <(lint_shell_scripts)
  mapfile -t pys < <(lint_py_files)
  [ "${#scripts[@]}" -gt 0 ] || {
    printf '没找到要检查的脚本（不在仓库根，或 git ls-files 不可用）\n' >&2
    return 1
  }

  for f in "${scripts[@]}"; do
    bash -n "$f" || {
      printf '语法错误: %s\n' "$f" >&2
      fail=1
    }
  done

  # 静态检查的时间几乎全在 shellcheck 上（lib/doctor.sh 单独就 0.9 秒），按文件并行。
  # 代价：多进程输出会交错，每段仍以 `In <文件> line N:` 开头。
  if command -v shellcheck > /dev/null 2>&1; then
    jobs="$(nproc 2> /dev/null || echo 4)"
    # info 级里这两条是有意为之：SC2016（模板里的字面 $HOME）、SC2012（用 ls 读目录）
    printf '%s\n' "${scripts[@]}" |
      xargs -d '\n' -P "$jobs" -n 1 shellcheck -S warning -e SC2012,SC2016 || fail=1
  else
    printf '跳过 shellcheck（未安装）\n' >&2
  fi

  # 格式检查：lib/core/ 是 bashlet 上游的逐字拷贝，只留原样
  if command -v shfmt > /dev/null 2>&1; then
    mapfile -t fmt_targets < <(printf '%s\n' "${scripts[@]}" | grep -v '^lib/core/' || true)
    if [ "${#fmt_targets[@]}" -gt 0 ]; then
      if ! shfmt -d -i 2 -ci -sr -ln bash "${fmt_targets[@]}"; then
        printf '格式化：先跑 ./tests/run format 再提交\n' >&2
        fail=1
      fi
    fi
  else
    printf '跳过 shfmt（未安装）\n' >&2
  fi

  if [ "${#pys[@]}" -gt 0 ]; then
    # 编译产物写到临时目录，别在仓库里留 __pycache__
    local py="$root/.venv/bin/python"
    [ -x "$py" ] || py=python3
    PYTHONPYCACHEPREFIX="${TMPDIR:-/tmp}/omakase-pyc" "$py" -m py_compile "${pys[@]}" || fail=1
    ruff="$(lint_ruff)"
    if [ -n "$ruff" ]; then
      $ruff check "${pys[@]}" || fail=1
      $ruff format --check "${pys[@]}" || fail=1
    else
      printf '跳过 ruff（没装：uv pip install -r tests/requirements-dev.txt）\n' >&2
    fi
  fi

  if [ "$fail" -eq 0 ]; then
    printf '静态检查通过（%d 个脚本，%d 个 py）\n' "${#scripts[@]}" "${#pys[@]}"
  fi
  return "$fail"
}
