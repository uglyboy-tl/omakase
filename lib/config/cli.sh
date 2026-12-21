#!/usr/bin/env bash
# config/cli.sh - `omakase config` 命令入口：读键 / set / reset（引擎在 lib/config/engine.sh）

import core/args config/engine

_config_set_cli() {
  args.init "写配置到 local.conf（值等于默认值时会删掉该配置行）"
  args.add_options "ARG" "键 值" "配置键与要写入的值"
  args.process "$@"
  local _args_name
  args.args _args_name
  declare -n pos="$_args_name"
  if [ "${#pos[@]}" -ne 2 ]; then
    printf '用法: omakase config set <键> <值>\n' >&2
    return 1
  fi
  config_set "${pos[0]}" "${pos[1]}"
}

_config_reset_cli() {
  args.init "删除 local.conf 里的配置行，恢复默认值"
  args.add_options "ARG" "键" "配置键名"
  args.process "$@"
  local _args_name
  args.args _args_name
  declare -n pos="$_args_name"
  if [ "${#pos[@]}" -ne 1 ]; then
    printf '用法: omakase config reset <键>\n' >&2
    return 1
  fi
  config_reset "${pos[0]}"
}

config_cli() {
  case "${1:-}" in
    set)
      shift
      _config_set_cli "$@"
      return
      ;;
    reset)
      shift
      _config_reset_cli "$@"
      return
      ;;
  esac
  args.init "读配置值：一行一个，与参数同序"
  args.add_options "ARG" "键" "配置键名，可给多个"
  args.add_options "EXAMPLE" "ui_font_family volume_step" "一次读多个键"
  args.process "$@"
  local _args_name
  args.args _args_name
  declare -n pos="$_args_name"
  if [ "${#pos[@]}" -eq 0 ]; then
    args.show_help >&2
    return 1
  fi
  local key value
  for key in "${pos[@]}"; do
    value=""
    omakase_conf_var value "$key"
    printf '%s\n' "$value"
  done
}
