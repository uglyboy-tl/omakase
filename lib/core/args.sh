#!/usr/bin/env bash
# 取自 bashlet 的 lib/core/args.sh（MIT），原样复制，只换掉依赖出处：
# std/array 见 core/array.sh；core/usage 见 core/usage.sh；
# 错误信息直接用 core/console，不经过 bashlet 的分级日志。
# 另外只把五条错误信息改成了中文，解析逻辑与上游一字不差。

import core/console
import core/array
import core/usage
import core/output

declare -gA _ARGS_SUBCOMMANDS=()
declare -gA _ARGS_SUBCOMMANDS_DESC=()
declare -ga _ARGS_OPTIONS=()
declare -gA _ARGS_OPTIONS_SWITCH=()
declare -gA _ARGS_OPTIONS_TYPE=()
declare -g _ARGS_CURRENT_SUBCOMMAND=""
declare -gA _ARGS_HELP_OPTIONS=()
declare -gA _ARGS_HELP_ARGS=()
declare -gA _ARGS_HELP_EXAMPLES=()
declare -gA _ARGS_HELP_NOTICES=()

args.name() { usage.name.set "$1"; }

args.description() { usage.description.set "$1" || return 1; }

args.init() {
	_ARGS_OPTIONS=()
	declare -gA _ARGS_OPTIONS_SWITCH=()
	declare -gA _ARGS_OPTIONS_TYPE=()
	declare -gA _ARGS_HELP_OPTIONS=()
	declare -gA _ARGS_HELP_ARGS=()
	declare -gA _ARGS_HELP_EXAMPLES=()
	declare -gA _ARGS_HELP_NOTICES=()
	usage.description.set "${1:-}" || { [[ -n $_ARGS_CURRENT_SUBCOMMAND ]] && usage.description.set "${_ARGS_SUBCOMMANDS_DESC[$_ARGS_CURRENT_SUBCOMMAND]}"; }
	args.add_options "help" "h" "显示帮助信息"
}

args.add_options() {
	local type="${4:-}" key subcommand
	: "${type:="NONE"}"
	[[ -n $_ARGS_CURRENT_SUBCOMMAND ]] && subcommand=" $_ARGS_CURRENT_SUBCOMMAND" || subcommand=""
	case ${1^^} in
		"ARG") [[ -n $2 ]] && _ARGS_HELP_ARGS["$2"]="${3}" && _ARGS_OPTIONS_TYPE["$2"]="${type}" ;;
		"EXAMPLE") _ARGS_HELP_EXAMPLES["${0##*/}$subcommand $2"]="${3}" ;;
		"NOTICE") _ARGS_HELP_NOTICES+=(["${2}"]="") ;;
		*)
			_ARGS_OPTIONS_TYPE["$1"]="${type}"
			_ARGS_OPTIONS+=("$1")
			[[ -n $2 ]] && {
				_ARGS_OPTIONS_SWITCH["$1"]="$2"
				_ARGS_OPTIONS_SWITCH["$2"]="$1"
				_ARGS_OPTIONS+=("$2")
			}
			key=""
			[[ -n $2 ]] && key="-$2, "
			key+="--$1"
			[[ -n ${4+x} ]] && key+=" $type"
			_ARGS_HELP_OPTIONS["${key}"]="${3}"
			;;
	esac
}

args.add_subcommand() {
	[[ -n $_ARGS_CURRENT_SUBCOMMAND ]] && return 0
	_ARGS_SUBCOMMANDS["$1"]="$3"
	_ARGS_SUBCOMMANDS_DESC["$1"]="$2"
}

args.add_subcommand_from() { # <模块> <名字> <描述> <函数>
	args.add_subcommand "$2" "$3" "@lazy:$1:$4"
}

args.add_subcommand_exec() { # <名字> <描述> <命令>
	args.add_subcommand "$1" "$2" "@exec:$3"
}

args.dispatch() {
	local cmd="${1:-}"
	[[ -v "_ARGS_SUBCOMMANDS[$cmd]" ]] && {
		local handler="${_ARGS_SUBCOMMANDS[$cmd]}" module fn
		_ARGS_CURRENT_SUBCOMMAND="$cmd"
		shift
		case "$handler" in
			@lazy:*)
				handler="${handler#@lazy:}"
				module="${handler%%:*}"
				fn="${handler#*:}"
				import "$module" || exit 1
				"$fn" "$@"
				;;
			@exec:*)
				exec "${handler#@exec:}" "$@"
				;;
			*) "$handler" "$@" ;;
		esac
		exit $?
	}
	return 1
}

args.process() {
	[[ -z $_ARGS_CURRENT_SUBCOMMAND ]] && args.dispatch "$@" && exit 0
	args.parse "$@"
	args.verify || {
		args.show_help
		exit 1
	}
	args.has "-h" "--help" && args.show_help && exit 0 || true
}

args.parse() {
	declare -ga _ARGS_OPTS=()
	declare -ga _ARGS_ARGS=()
	declare -gA _ARGS_OPT_ARGS=()

	local end=0 last=""
	for arg in "$@"; do
		if [[ $arg == '--' ]]; then
			end=1
			last=""
		elif ((!end)) && [[ $arg =~ ^- ]]; then
			if [[ $arg =~ ^-[a-zA-Z]{2,}$ ]]; then
				local c="${arg:1}"
				for ((i = 0; i < ${#c}; i++)); do
					last="-${c:i:1}"
					_ARGS_OPTS+=("$last")
				done
			else
				_ARGS_OPTS+=("$arg")
				last="$arg"
			fi
		else
			_ARGS_ARGS+=("$arg")
			[[ $last ]] && _ARGS_OPT_ARGS["$last"]=$((${#_ARGS_ARGS[@]} - 1)) && last=""
		fi
	done
	return 0
}

args.verify() {
	for option in "${_ARGS_OPTS[@]}"; do
		local opt="${option#--}" another
		opt="${opt#-}"
		array.contains _ARGS_OPTIONS "$opt" || {
			console.stderr "未知选项: $option"
			return 1
		}
		array.contains _ARGS_OPTIONS_SWITCH "$opt" && {
			another=${_ARGS_OPTIONS_SWITCH[$opt]}
			args.has "-$another" "--$another" && console.stderr "选项重复" && return 1
			[[ $option =~ ^-[a-zA-Z]$ ]] && opt=$another
		}
		case ${_ARGS_OPTIONS_TYPE[$opt]} in
			"NONE") unset "_ARGS_OPT_ARGS[$option]" 2> /dev/null || true ;;
			*) [[ -z ${_ARGS_OPT_ARGS[$option]+x} ]] && console.stderr "选项 $option 缺少值" && return 1 ;;
		esac
	done
	array.has_duplicates _ARGS_OPTS && console.stderr "选项重复" && return 1
	local -a _ARGS_TEMP_ARGS=("${_ARGS_ARGS[@]}")
	for value in "${_ARGS_OPT_ARGS[@]}"; do
		unset "_ARGS_TEMP_ARGS[$value]"
	done
	_ARGS_FINAL_ARGS=("${_ARGS_TEMP_ARGS[@]}")
	[[ ${#_ARGS_HELP_ARGS[@]} -eq 0 && ${#_ARGS_FINAL_ARGS[@]} -gt 0 ]] && console.stderr "不接受位置参数" && return 1 || true
}

args.has() {
	for o in "$@"; do
		array.contains _ARGS_OPTS "$o" && return 0
	done
	return 1
}

args.get() {
	declare -p _ARGS_OPT_ARGS &> /dev/null || return 1
	local i
	for o in "$@"; do
		i="${_ARGS_OPT_ARGS[$o]:-}"
		[[ $i ]] || continue
		args.arg "$i"
		return 0
	done
	return 1
}

args.get.into() {
	local _d="${1:-}" _i _o
	[[ -n $_d ]] || return 1
	shift
	declare -p _ARGS_OPT_ARGS &> /dev/null || return 1
	for _o in "$@"; do
		_i="${_ARGS_OPT_ARGS[$_o]:-}"
		[[ $_i ]] || continue
		output.write "$_d" "${_ARGS_ARGS[$_i]}"
		return
	done
	return 1
}

# 写入的是数组变量名（调用方再 declare -n）；不传输出变量时打印该名字
args.args() { output.write "${1:-}" _ARGS_FINAL_ARGS '%s\n'; }

args.arg() { array.get _ARGS_ARGS "$1"; }

args.show_help() {
	usage.show _ARGS_HELP_OPTIONS _ARGS_HELP_ARGS _ARGS_HELP_EXAMPLES _ARGS_HELP_NOTICES
}
