#!/usr/bin/env bash
# cov.sh - 覆盖率实现，入口是 `./tests/run cov`（`--bash` / `--py` 只跑一半）。
# bash 走 BASH_ENV + xtrace，python 子进程走 sitecustomize + 沙盒里的覆盖版解释器；
# 机制与坑的注释在各自的实现处（cov.py / omakase.py:Sandbox）。

cov_root() { cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd; }

cov_usage() {
  printf '用法: tests/run cov [--bash|--py]\n' >&2
}

cov_run() {
  local want_bash=1 want_py=1 arg
  for arg in "$@"; do
    case "$arg" in
      --bash) want_py=0 ;;
      --py) want_bash=0 ;;
      --both) ;;
      *)
        cov_usage; return 1
        ;;
    esac
  done

  local root
  root="$(cov_root)"
  cd "$root" || return 1

  local tmp
  tmp="${TMPDIR:-/tmp}/omakase-cov.$$"
  mkdir -p "$tmp/py-data" || return 1
  local rc=0

  # ---- bash：xtrace 轨迹（PS4 里的 BASH_SOURCE 在 `bash -c` 顶层未定义，:- 兜底）----
  local trace="" helper=""
  if [ "$want_bash" = 1 ]; then
    trace="$tmp/bash.trace"
    helper="$tmp/bash-env"
    cat > "$helper" << EOF
exec 9>>"$trace"
export BASH_XTRACEFD=9
PS4='+@\${BASH_SOURCE:-?}:\${LINENO}: '
set -x
EOF
  fi

  # ---- python：sitecustomize 自动启动 coverage，每个子进程写自己的数据文件 ----
  local pyrc="$tmp/coverage.rc" scdir="$tmp/site"
  if [ "$want_py" = 1 ]; then
    mkdir -p "$scdir"
    cat > "$scdir/sitecustomize.py" << 'EOF'
# 只在覆盖率跑法里出现：让任何子 python 进程自动计入 coverage
try:
    import coverage

    coverage.process_startup()
except Exception:  # 系统 python 没装 coverage 时静默跳过，不污染被测进程
    pass
EOF
    cat > "$pyrc" << EOF
[run]
parallel = True
data_file = $tmp/py-data/.coverage
include =
    lib/python/*
    lib/sys-screensaver/*
[report]
show_missing = True
EOF
  fi

  printf '跑用例并记录覆盖率（约 25 秒）…\n' >&2
  local -a envs=()
  [ "$want_bash" = 1 ] && envs+=("BASH_ENV=$helper")
  if [ "$want_py" = 1 ]; then
    envs+=("COVERAGE_PROCESS_START=$pyrc" "PYTHONPATH=$scdir" "COVERAGE_FILE=$tmp/py-data/.coverage")
  fi
  # shellcheck disable=SC2086 # 每个元素是一个 KEY=VALUE，要原样交给 env
  env "${envs[@]}" "$root/tests/run" pytest -n0 -q > /dev/null 2>&1 || {
    printf '用例没有全绿，覆盖率数字仅供参考\n' >&2
    rc=1
  }

  if [ "$want_bash" = 1 ]; then
    printf '\nbash 行覆盖（doctor / setup / vendor 不计入）：\n' >&2
    # 一个 bash 进程都没起过时文件不存在，别让 cov.py 抛 FileNotFoundError
    [ -f "$trace" ] || : > "$trace"
    python3 "$root/tests/support/cov.py" "$trace" || rc=$?
  fi

  if [ "$want_py" = 1 ]; then
    printf '\npython 子进程覆盖（lib/python、lib/sys-screensaver）：\n' >&2
    if [ -n "$(find "$tmp/py-data" -name '.coverage.*' -print -quit)" ]; then
      COVERAGE_FILE="$tmp/py-data/.coverage" "$root/.venv/bin/coverage" combine --quiet || true
      COVERAGE_FILE="$tmp/py-data/.coverage" "$root/.venv/bin/coverage" report || rc=$?
    else
      printf '没收到任何 python 子进程数据：检查沙盒里的 python3 是不是被换成了带 coverage 的解释器\n' >&2
      rc=1
    fi
  fi

  rm -rf "$tmp"
  return "$rc"
}
