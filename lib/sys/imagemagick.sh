#!/usr/bin/env bash
# shellcheck disable=SC2034  # IMAGEMAGICK_ERROR / IMAGEMAGICK_BIN 由调用方读取
# sys/imagemagick.sh - ImageMagick 命令探测与执行（magick / convert，纯能力，无 CLI）

IMAGEMAGICK_BIN=""
IMAGEMAGICK_ERROR=""

sys_imagemagick_available() {
  local cmd
  IMAGEMAGICK_BIN=""
  IMAGEMAGICK_ERROR=""
  for cmd in magick convert; do
    if command -v "$cmd" > /dev/null 2>&1; then
      IMAGEMAGICK_BIN="$cmd"
      return 0
    fi
  done
  IMAGEMAGICK_ERROR="缺少 ImageMagick（magick|convert）"
  return 1
}

sys_imagemagick_doctor() {
  if sys_imagemagick_available; then
    printf 'check\tok\tImageMagick 可用（%s）\t\n' "$IMAGEMAGICK_BIN"
  else
    printf 'check\tbad\t%s\t安装 ImageMagick（magick 或 convert）\n' "$IMAGEMAGICK_ERROR"
  fi
}

sys_imagemagick_run() { # [ImageMagick 参数...]
  IMAGEMAGICK_ERROR=""
  sys_imagemagick_available || return 1
  "$IMAGEMAGICK_BIN" "$@" || {
    IMAGEMAGICK_ERROR="ImageMagick 执行失败"
    return 1
  }
}
