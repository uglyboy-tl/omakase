"""内置 X11 截图的纯函数：像素格式转换与 PNG 编码（不开显示也能测）。"""

from __future__ import annotations

import importlib.util
import struct
import zlib
from pathlib import Path

import pytest


@pytest.fixture(scope="module")
def shot():
    path = Path(__file__).resolve().parents[2] / "lib" / "api" / "screenshot" / "x11_screenshot.py"
    spec = importlib.util.spec_from_file_location("x11_screenshot", path)
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


MASKS = (0xFF0000, 0xFF00, 0xFF)


def test_32bpp_lsb_converts_bgrx_to_rgb(shot):
    raw = bytes([0x30, 0x20, 0x10, 0x00, 0x60, 0x50, 0x40, 0x00])
    assert shot.image_to_rgb(raw, 2, 1, 8, 32, 0, MASKS) == bytes(
        [0x10, 0x20, 0x30, 0x40, 0x50, 0x60]
    )


def test_32bpp_msb_converts_xrgb_to_rgb(shot):
    raw = bytes([0x00, 0x10, 0x20, 0x30, 0x00, 0x40, 0x50, 0x60])
    assert shot.image_to_rgb(raw, 2, 1, 8, 32, 1, MASKS) == bytes(
        [0x10, 0x20, 0x30, 0x40, 0x50, 0x60]
    )


def test_24bpp_handles_row_padding(shot):
    raw = bytes([0x30, 0x20, 0x10, 0x60, 0x50, 0x40, 0xAA, 0xBB])
    assert shot.image_to_rgb(raw, 2, 1, 8, 24, 0, MASKS) == bytes(
        [0x10, 0x20, 0x30, 0x40, 0x50, 0x60]
    )
    raw_msb = bytes([0x10, 0x20, 0x30, 0x40, 0x50, 0x60])
    assert shot.image_to_rgb(raw_msb, 2, 1, 6, 24, 1, MASKS) == bytes(
        [0x10, 0x20, 0x30, 0x40, 0x50, 0x60]
    )


@pytest.mark.parametrize("masks,bpp", [((0xFF, 0xFF00, 0xFF0000), 32), (MASKS, 16)])
def test_unsupported_visual_reports(shot, masks, bpp):
    with pytest.raises(ValueError):
        shot.image_to_rgb(bytes(64), 1, 1, 8, bpp, 0, masks)


def test_png_chunks_and_pixels(shot):
    rgb = bytes([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12])
    data = shot.png_bytes(2, 2, rgb)
    assert data[:8] == b"\x89PNG\r\n\x1a\n"

    chunks = {}
    offset = 8
    while offset < len(data):
        length = struct.unpack(">I", data[offset : offset + 4])[0]
        tag = data[offset + 4 : offset + 8]
        body = data[offset + 8 : offset + 8 + length]
        chunks[tag] = body
        offset += 12 + length
    assert struct.unpack(">IIBBBBB", chunks[b"IHDR"])[:4] == (2, 2, 8, 2)
    scan = zlib.decompress(chunks[b"IDAT"])
    assert scan == b"\x00" + rgb[:6] + b"\x00" + rgb[6:]


def test_wrong_rgb_size_raises(shot):
    with pytest.raises(ValueError):
        shot.png_bytes(2, 2, b"123")
