#!/usr/bin/env bash
# core/cache.sh - 通用 TTL 缓存：按命名空间+键存内容，只做存储与新鲜度判定
#
# 取自 bashlet 的 lib/std/cache.sh（MIT），只把 import 路径换成 core/output、core/path。
#
# 只做**存储与新鲜度判定**——「什么时候允许缓存、命中要不要打日志、失败要不要降级用旧值」
# 是调用方的策略（见 ext/requests.cache 的过期降级、各脚本自己的开关与 TTL 默认值）。
#
# 目录走 core/path:path.cache_dir，所以 SCRIPT_CACHE_DIR / XDG_CACHE_HOME 能覆盖；
# 命名空间落成子目录，互不干扰。键取哈希：优先 sha256sum，取不到退回 cksum。
# cache.dir/cache.path 支持末尾可选输出变量，cache.get 支持第 4 个；cache.key 输出并写 _CACHE_KEY，
# cache.path 同时写 _CACHE_PATH；不传变量时打印，内部路径拼装不层层起子 shell。
# 仅面向文本内容（不含 NUL）；cache.get 保留尾部换行。

import core/output
import core/path

_CACHE_DIR=""
_CACHE_PATH=""
_CACHE_KEY=""

# 每次重算目录：公开 API 多在 $(...) 子 shell 里调用，缓存赋值回不来
_cache.resolve_dir() {
	local dir
	path.cache_dir dir || return 1
	[[ -n ${1:-} ]] && dir="$dir/$1"
	[[ -d $dir ]] || mkdir -p "$dir" 2> /dev/null || return 1
	_CACHE_DIR="$dir"
}

_cache.resolve_path() {
	local key="${2:-}"
	# 键含 / 或 .. 会写到自己命名空间外面去
	[[ $key != */* && $key != *..* ]] || return 1
	_cache.resolve_dir "${1:-default}" || return 1
	_CACHE_PATH="$_CACHE_DIR/$key"
}

cache.dir() {
	_cache.resolve_dir "${1:-}" || return 1
	output.write "${2:-}" "$_CACHE_DIR"
}

cache.key() {
	# 命令替换会丢弃 NUL，用内建拼接避免撞键；结果同时写入 _CACHE_KEY
	local s r n
	if command -v sha256sum > /dev/null 2>&1; then
		s="$(printf '%s\0' "$@" | sha256sum)"
		_CACHE_KEY="${s:0:40}"
	else
		# 无 sha256sum 时退回 cksum；用 - 分隔校验和与长度
		s="$(printf '%s\0' "$@" | cksum)"
		read -r r n <<< "$s"
		_CACHE_KEY="$r-$n"
	fi
	printf '%s' "$_CACHE_KEY"
}

cache.path() {
	_cache.resolve_path "$1" "$2" || return 1
	output.write "${3:-}" "$_CACHE_PATH"
}

cache.fresh() {
	local file="$1" ttl="${2:-0}" mtime
	[[ -f $file ]] || return 1
	[[ $ttl =~ ^[0-9]+$ ]] || return 1
	((ttl > 0)) || return 1
	mtime=$(stat -c %Y "$file" 2> /dev/null) || mtime=$(stat -f %m "$file" 2> /dev/null) || return 1
	local now
	printf -v now '%(%s)T' -1
	((now - mtime < ttl))
}

cache.put() {
	_cache.resolve_path "$1" "$2" || return 1
	local f="$_CACHE_PATH" tmp="$_CACHE_PATH.$$"
	printf '%s' "${3:-}" > "$tmp" 2> /dev/null || {
		rm -f "$tmp"
		return 1
	}
	mv -f "$tmp" "$f" 2> /dev/null || {
		rm -f "$tmp"
		return 1
	}
}

cache.get() {
	_cache.resolve_path "$1" "$2" || return 1
	local _f="$_CACHE_PATH" _c=""
	cache.fresh "$_f" "${3:-0}" || return 1
	# 文本缓存（不含 NUL），内建读文件省 cat；保留尾部换行
	[[ -r $_f ]] || return 1
	IFS= read -r -d '' _c < "$_f" || [[ -n $_c || ! -s $_f ]] || return 1
	output.write "${4:-}" "$_c"
}

cache.clear() {
	_cache.resolve_dir "${1:-}" || return 1
	rm -rf "$_CACHE_DIR"
}
