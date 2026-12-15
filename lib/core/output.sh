#!/usr/bin/env bash
# core/output.sh - 通用输出：传变量名就写变量，否则按格式打印（取自 bashlet lib/std/output.sh）

output.write() { # <var> <value> [fmt]
	[[ -n ${1:-} ]] || {
		# shellcheck disable=SC2059
		printf "${3:-%s}" "$2"
		return 0
	}
	printf -v "$1" '%s' "$2"
}
