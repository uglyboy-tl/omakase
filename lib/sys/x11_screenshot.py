#!/usr/bin/env python3
"""内置 X11 全屏截图：ctypes 抓根窗口 + 标准库 zlib 写 PNG。

不依赖外部命令：X11 会话里 libX11.so.6 必然存在，python3 又是本项目的核心依赖，
所以默认截图不需要 maim / scrot / ImageMagick。只做全屏，选区交给配置的外部工具。
"""

import ctypes
import struct
import sys
import zlib

ZPIXMAP = 2
LSBFIRST = 0


class XImage(ctypes.Structure):
    # 只声明到读取需要的字段；后面的 funcs 表用不到
    _fields_ = [
        ("width", ctypes.c_int),
        ("height", ctypes.c_int),
        ("xoffset", ctypes.c_int),
        ("format", ctypes.c_int),
        ("data", ctypes.c_void_p),
        ("byte_order", ctypes.c_int),
        ("bitmap_unit", ctypes.c_int),
        ("bitmap_bit_order", ctypes.c_int),
        ("bitmap_pad", ctypes.c_int),
        ("depth", ctypes.c_int),
        ("bytes_per_line", ctypes.c_int),
        ("bits_per_pixel", ctypes.c_int),
        ("red_mask", ctypes.c_ulong),
        ("green_mask", ctypes.c_ulong),
        ("blue_mask", ctypes.c_ulong),
        ("obdata", ctypes.c_void_p),
    ]


def image_to_rgb(raw, width, height, bytes_per_line, bits_per_pixel, byte_order, masks):
    """把 XImage 原始像素转成 RGB；只支持常见的 24/32bpp 与标准 RGB mask。"""
    red_mask, green_mask, blue_mask = masks
    if (red_mask, green_mask, blue_mask) != (0xFF0000, 0xFF00, 0xFF):
        raise ValueError(
            f"不支持的 X11 像素掩码：{red_mask:#x} {green_mask:#x} {blue_mask:#x}；"
            "可改 screenshot_backend=maim 等外部截图工具"
        )
    if bits_per_pixel not in (24, 32):
        raise ValueError(
            f"不支持的 X11 像素深度：{bits_per_pixel}bpp；可改 screenshot_backend=maim 等外部截图工具"
        )

    pixel_bytes = bits_per_pixel // 8
    # LSBFirst 32bpp: 0x00RRGGBB 存成 B,G,R,X；MSBFirst: 0x00RRGGBB 存成 X,R,G,B
    if bits_per_pixel == 32:
        offsets = (2, 1, 0) if byte_order == LSBFIRST else (1, 2, 3)
    else:
        offsets = (2, 1, 0) if byte_order == LSBFIRST else (0, 1, 2)

    out = bytearray()
    for y in range(height):
        start = y * bytes_per_line
        row = raw[start : start + width * pixel_bytes]
        rgb = bytearray(width * 3)
        rgb[0::3] = row[offsets[0] :: pixel_bytes]
        rgb[1::3] = row[offsets[1] :: pixel_bytes]
        rgb[2::3] = row[offsets[2] :: pixel_bytes]
        out += rgb
    return bytes(out)


def png_bytes(width, height, rgb):
    """RGB 连续行 -> PNG（filter 0）；只用标准库，省掉 ImageMagick 依赖。"""
    if len(rgb) != width * height * 3:
        raise ValueError("RGB 数据长度与宽高不符")

    def chunk(tag: bytes, body: bytes) -> bytes:
        return (
            struct.pack(">I", len(body))
            + tag
            + body
            + struct.pack(">I", zlib.crc32(tag + body) & 0xFFFFFFFF)
        )

    stride = width * 3
    scan = bytearray()
    for y in range(height):
        scan += b"\x00"
        scan += rgb[y * stride : (y + 1) * stride]
    return (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
        + chunk(b"IDAT", zlib.compress(bytes(scan), 6))
        + chunk(b"IEND", b"")
    )


def capture(out_path):
    x11 = ctypes.CDLL("libX11.so.6")
    x11.XOpenDisplay.restype = ctypes.c_void_p
    x11.XOpenDisplay.argtypes = [ctypes.c_char_p]
    x11.XDefaultScreen.restype = ctypes.c_int
    x11.XDefaultScreen.argtypes = [ctypes.c_void_p]
    x11.XRootWindow.restype = ctypes.c_ulong
    x11.XRootWindow.argtypes = [ctypes.c_void_p, ctypes.c_int]
    x11.XDisplayWidth.restype = ctypes.c_int
    x11.XDisplayWidth.argtypes = [ctypes.c_void_p, ctypes.c_int]
    x11.XDisplayHeight.restype = ctypes.c_int
    x11.XDisplayHeight.argtypes = [ctypes.c_void_p, ctypes.c_int]
    x11.XGetImage.restype = ctypes.c_void_p
    x11.XGetImage.argtypes = [
        ctypes.c_void_p,
        ctypes.c_ulong,
        ctypes.c_int,
        ctypes.c_int,
        ctypes.c_uint,
        ctypes.c_uint,
        ctypes.c_ulong,
        ctypes.c_int,
    ]
    x11.XDestroyImage.argtypes = [ctypes.c_void_p]
    x11.XCloseDisplay.argtypes = [ctypes.c_void_p]

    dpy = x11.XOpenDisplay(None)
    if not dpy:
        raise RuntimeError("无法打开 X 显示（DISPLAY 未设置或不可连接）")
    try:
        screen = x11.XDefaultScreen(dpy)
        root = x11.XRootWindow(dpy, screen)
        width = x11.XDisplayWidth(dpy, screen)
        height = x11.XDisplayHeight(dpy, screen)
        ptr = x11.XGetImage(dpy, root, 0, 0, width, height, ctypes.c_ulong(-1).value, ZPIXMAP)
        if not ptr:
            raise RuntimeError("XGetImage 失败")
        try:
            image = ctypes.cast(ptr, ctypes.POINTER(XImage)).contents
            raw = ctypes.string_at(image.data, image.bytes_per_line * image.height)
            rgb = image_to_rgb(
                raw,
                image.width,
                image.height,
                image.bytes_per_line,
                image.bits_per_pixel,
                image.byte_order,
                (image.red_mask, image.green_mask, image.blue_mask),
            )
            data = png_bytes(image.width, image.height, rgb)
        finally:
            x11.XDestroyImage(ptr)
    finally:
        x11.XCloseDisplay(dpy)

    try:
        with open(out_path, "wb") as fh:
            fh.write(data)
    except OSError as exc:
        raise RuntimeError(f"写入失败 {out_path}：{exc}") from exc


def main(argv):
    if len(argv) != 2:
        sys.stderr.write("用法: x11_screenshot.py <输出.png>\n")
        return 2
    try:
        capture(argv[1])
    except (OSError, RuntimeError, ValueError) as exc:
        sys.stderr.write(f"x11_screenshot.py: {exc}\n")
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
