#!/usr/bin/env bash
# core/path.sh - 提供脚本专用的各类路径
#
# 取自 bashlet 的 lib/std/path.sh（MIT），函数与实现保持原样。
# 应用名与四个 XDG 的导出也在本文件，入口只需 `import core/path`。

import core/output

# 仓库根：本文件在 lib/core/ 下，向上两级；调用方不用再各自 readlink 一遍
: "${OMAKASE_HOME:=$(cd "${BASH_SOURCE[0]%/*}/../.." && pwd)}"
export OMAKASE_HOME

: "${XDG_CONFIG_HOME:=$HOME/.config}"
: "${XDG_DATA_HOME:=$HOME/.local/share}"
: "${XDG_STATE_HOME:=$HOME/.local/state}"
: "${XDG_CACHE_HOME:=$HOME/.cache}"

# 应用名：path.*_dir 用它拼 $XDG_*/<名字>
# shellcheck disable=SC2034
SCRIPT_NAME=omakase

# 导出：重载命令走 `sh -c`、fzf 预览的 image_preview.py 都是子进程，读不到未导出的变量。
# SCRIPT_NAME 不导出：子进程自己会 import core/path（它就是本文件）拿到同一个名字。
export XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME

path.script_name() {
	output.write "${1:-}" "${SCRIPT_NAME,,}" '%s\n'
}

path.config_dir() {
	: "${SCRIPT_CONFIG_DIR:=$XDG_CONFIG_HOME/${SCRIPT_NAME,,}}"
	output.write "${1:-}" "$SCRIPT_CONFIG_DIR" '%s\n'
}

path.data_dir() {
	: "${SCRIPT_DATA_DIR:=$XDG_DATA_HOME/${SCRIPT_NAME,,}}"
	output.write "${1:-}" "$SCRIPT_DATA_DIR" '%s\n'
}

path.state_dir() {
	: "${SCRIPT_STATE_DIR:=$XDG_STATE_HOME/${SCRIPT_NAME,,}}"
	output.write "${1:-}" "$SCRIPT_STATE_DIR" '%s\n'
}

path.cache_dir() {
	: "${SCRIPT_CACHE_DIR:=$XDG_CACHE_HOME/${SCRIPT_NAME,,}}"
	output.write "${1:-}" "$SCRIPT_CACHE_DIR" '%s\n'
}

path.log_dir() {
	: "${SCRIPT_STATE_DIR:=$XDG_STATE_HOME/${SCRIPT_NAME,,}}"
	: "${SCRIPT_LOG_DIR:=$SCRIPT_STATE_DIR/logs}"
	output.write "${1:-}" "$SCRIPT_LOG_DIR" '%s\n'
}
