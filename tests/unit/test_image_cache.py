"""image_cache 的失效、转换与裁剪边界（不碰真实图片/缓存目录）。"""

from __future__ import annotations

import os
import struct
from types import SimpleNamespace

import pytest


def make_png(width: int, height: int, payload: bytes = b"") -> bytes:
    return (
        b"\x89PNG\r\n\x1a\n"
        + struct.pack(">I", 13)
        + b"IHDR"
        + struct.pack(">II", width, height)
        + b"\x08\x06\x00\x00\x00"
        + payload
    )


@pytest.fixture
def cache(py_lib, box, monkeypatch):
    import image_cache

    cache_dir = box.cache / "image-cache"
    cache_dir.mkdir(parents=True)
    monkeypatch.setattr(image_cache, "CACHE_DIR", cache_dir)
    return image_cache


def test_cached_png_is_reused_without_conversion(cache, box, monkeypatch):
    src = box.home / "a.png"
    png = make_png(10, 10)
    src.write_bytes(png)
    first = cache.get_png_bytes(str(src), 20, 20)
    assert first == png

    def boom(*_args):
        raise AssertionError("缓存命中时不该再转换")

    monkeypatch.setattr(cache, "_to_png", boom)
    assert cache.get_png_bytes(str(src), 20, 20) == png


def test_corrupt_cache_entry_is_rebuilt(cache, box):
    src = box.home / "a.png"
    png = make_png(10, 10)
    src.write_bytes(png)
    cache.cache_path(str(src)).write_bytes(b"not a png")
    assert cache.get_png_bytes(str(src)) == png
    assert cache.cache_path(str(src)).read_bytes() == png


def test_source_mtime_and_size_change_invalidate_cache(cache, box):
    src = box.home / "a.png"
    first = make_png(10, 10, b"a")
    second = make_png(10, 10, b"bb")
    src.write_bytes(first)
    key1 = cache.cache_path(str(src))
    os.utime(src, ns=(1_000_000_000, 1_000_000_000))
    key2 = cache.cache_path(str(src))
    assert key1 != key2
    src.write_bytes(second)
    os.utime(src, ns=(1_000_000_000, 1_000_000_000))
    key3 = cache.cache_path(str(src))
    assert key3 != key2, "只改大小（mtime 不变）也要换键"


def test_large_png_calls_magick_with_resize(cache, box, monkeypatch):
    src = box.home / "big.png"
    src.write_bytes(make_png(100, 100))
    calls = []

    def fake_run(args, **kwargs):
        calls.append(args)
        return SimpleNamespace(stdout=make_png(20, 30))

    monkeypatch.setattr(
        cache.shutil, "which", lambda name: "/fake/magick" if name == "magick" else None
    )
    monkeypatch.setattr(cache.subprocess, "run", fake_run)
    data = cache.get_png_bytes(str(src), 20, 30)
    assert data == make_png(20, 30)
    assert calls == [["/fake/magick", str(src), "-auto-orient", "-resize", "20x30>", "png:-"]]


def test_magick_failure_falls_back_to_original_png(cache, box, monkeypatch):
    src = box.home / "big.png"
    png = make_png(100, 100)
    src.write_bytes(png)

    def fake_run(*_args, **_kwargs):
        raise OSError("magick crashed")

    monkeypatch.setattr(cache.shutil, "which", lambda name: "/fake/magick")
    monkeypatch.setattr(cache.subprocess, "run", fake_run)
    assert cache.get_png_bytes(str(src), 20, 20) == png


def test_non_png_without_magick_raises(cache, box, monkeypatch):
    src = box.home / "x.jpg"
    src.write_bytes(b"jpeg")
    monkeypatch.setattr(cache.shutil, "which", lambda name: None)
    with pytest.raises(RuntimeError, match="cannot decode"):
        cache.get_png_bytes(str(src))


def test_prune_is_throttled_between_new_images(cache, box, monkeypatch):
    calls = []
    monkeypatch.setattr(cache, "prune", lambda *a, **k: calls.append(1))
    for i in range(2):
        src = box.home / f"{i}.png"
        src.write_bytes(make_png(10, 10))
        cache.get_png_bytes(str(src))
    assert len(calls) == 1, calls


def test_prune_ignores_missing_cache_dir(cache, box, monkeypatch):
    monkeypatch.setattr(cache, "CACHE_DIR", box.cache / "does-not-exist")
    cache.prune(max_age_days=0)


def test_image_cache_cli_prune_and_usage(py, box):
    cache_dir = box.cache / "omakase" / "image-cache"
    cache_dir.mkdir(parents=True)
    stale = cache_dir / "old.png"
    stale.write_bytes(make_png(1, 1))
    os.utime(stale, (1, 1))
    py("image_cache.py", "--prune", "--max-age-days", "1").assert_rc(0)
    assert not stale.exists()
    r = py("image_cache.py").assert_rc(2)
    assert "需要 --from-image 或 --prune" in r.err
