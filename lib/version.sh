#!/usr/bin/env bash
# version.sh - 产品版本，唯一来源是 pyproject.toml 的 [project].version。
# 只给 --version / doctor / 关于页这类地方按需 import：入口是热路径，别在启动时读文件。

# 只认顶格的 `version = "..."`：工具段里的同名键都带前缀，不会误匹配。
version_read() {
  local line
  if [ -r "$OMAKASE_HOME/pyproject.toml" ]; then
    while IFS= read -r line; do
      case "$line" in
        'version = "'*)
          line="${line#*\"}"
          printf '%s' "${line%%\"*}"
          return 0
          ;;
      esac
    done < "$OMAKASE_HOME/pyproject.toml"
  fi
  printf 'dev'
}
