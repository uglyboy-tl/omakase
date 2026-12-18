"""image_preview 的纯协议/几何逻辑：不连终端，不跑 kitty。"""

from __future__ import annotations

import builtins
import io
import struct
import tempfile
from types import SimpleNamespace

import pytest


def make_png(width: int, height: int) -> bytes:
    return (
        b"\x89PNG\r\n\x1a\n"
        + struct.pack(">I", 13)
        + b"IHDR"
        + struct.pack(">II", width, height)
        + b"\x08\x06\x00\x00\x00"
    )


@pytest.fixture
def preview(py_lib):
    import image_preview  # pyright: ignore[reportMissingImports]

    return image_preview


def test_parse_png_size_valid_and_errors(preview):
    png = make_png(12, 34)
    assert preview._parse_png_size(png) == (12, 34)
    for bad in (
        b"not png",
        b"\x89PNG\r\n\x1a\n" + b"short",
        b"\x89PNG\r\n\x1a\n" + struct.pack(">I", 12) + b"JUNK" + b"\x00" * 12,
        preview.PNG_SIGNATURE + struct.pack(">I", 13) + b"IHDR" + struct.pack(">II", 0, 1),
    ):
        with pytest.raises(ValueError):
            preview._parse_png_size(bad)


def test_read_png_accepts_bytes_and_path(preview, tmp_path):
    png = make_png(5, 6)
    assert preview._read_png(png) == (png, 5, 6)
    path = tmp_path / "p.png"
    path.write_bytes(png)
    assert preview._read_png(path) == (png, 5, 6)


def test_fit_cells_respects_explicit_limits(preview):
    geom = preview.TerminalGeometry(cols=80, rows=24, cell_width_px=8, cell_height_px=16)
    assert preview._fit_cells(1000, 1000, geom, cols=10, rows=4, newline=True) == (10, 4)
    assert preview._fit_cells(100, 200, geom, cols=10, rows=None, newline=True) == (10, 10)
    assert preview._fit_cells(50, 100, geom, cols=None, rows=10, newline=True) == (10, 10)
    with pytest.raises(ValueError):
        preview._fit_cells(10, 10, geom, cols=0, rows=None, newline=True)
    with pytest.raises(ValueError):
        preview._fit_cells(10, 10, geom, cols=None, rows=0, newline=True)


def test_fit_cells_scales_into_terminal_and_reserves_newline(preview):
    geom = preview.TerminalGeometry(cols=20, rows=10, cell_width_px=10, cell_height_px=20)
    # 图片 400x400，可用 20x9 格（newline 占一行）：高度先卡住 9 格，宽度缩到 180px = 18 格
    assert preview._fit_cells(400, 400, geom, cols=None, rows=None, newline=True) == (18, 9)
    # 小图不放大
    assert preview._fit_cells(10, 10, geom, cols=None, rows=None, newline=False) == (1, 1)


def test_placeholder_grid_encodes_image_id_and_checks_bounds(preview):
    grid = preview._placeholder_grid(3, 2, 0x010203)
    prefix = "\x1b[38;2;1;2;3m"
    assert grid.startswith(prefix)
    lines = grid[len(prefix) :].splitlines()
    assert len(lines) == 2
    assert all(
        line.startswith(preview.PLACEHOLDER + preview.DIACRITICS[i]) for i, line in enumerate(lines)
    )
    assert lines[0].count(preview.PLACEHOLDER) == 3
    assert grid.endswith("\x1b[39m")
    with pytest.raises(ValueError):
        preview._placeholder_grid(0, 1, 1)
    with pytest.raises(ValueError):
        preview._placeholder_grid(1, len(preview.DIACRITICS) + 1, 1)


def test_normalize_image_id(preview):
    assert 1 <= preview.normalize_image_id(None) < (1 << 24)
    assert preview.normalize_image_id(42) == 42
    with pytest.raises(ValueError):
        preview.normalize_image_id(0)
    with pytest.raises(ValueError):
        preview.normalize_image_id(1 << 24)


def test_tmux_wrapping_and_graphics_apc(preview):
    raw = b"\x1b_Ga=T;abc\x1b\\"
    wrapped = preview._wrap_tmux_passthrough(raw)
    assert wrapped == b"\x1bPtmux;\x1b\x1b_Ga=T;abc\x1b\x1b\\\x1b\\"
    assert preview._graphics_apc("a=T", b"x", passthrough="none") == b"\x1b_Ga=T;x\x1b\\"
    assert preview._graphics_apc("a=T", b"x", passthrough="tmux").startswith(b"\x1bPtmux;")


def test_transmit_chunks_split_with_metadata(preview):
    payload = b"0123456789abcdef"
    chunks = preview._iter_transmit_chunks(
        payload, cols=4, rows=3, image_id=7, chunk_size=8, passthrough="none"
    )
    assert len(chunks) == 3
    assert b"a=T,f=100,q=2,U=1,i=7,c=4,r=3,m=1;" in chunks[0]
    assert b"m=1;" in chunks[1] and b",c=4" not in chunks[1]
    assert b"m=0;" in chunks[-1]
    empty = preview._iter_transmit_chunks(
        b"", cols=1, rows=1, image_id=1, chunk_size=8, passthrough="none"
    )
    assert len(empty) == 1 and b"m=0;" in empty[0]


def test_resolve_passthrough(preview, monkeypatch):
    monkeypatch.delenv("TMUX", raising=False)
    assert preview._resolve_passthrough("auto") == "none"
    monkeypatch.setenv("TMUX", "x")
    monkeypatch.setattr(preview, "_warn_passthrough_off", lambda: None)
    assert preview._resolve_passthrough("auto") == "tmux"
    with pytest.raises(ValueError):
        preview._resolve_passthrough("bogus")


def test_kitty_env_hint(preview, monkeypatch):
    monkeypatch.setattr(preview, "_tmux_client_term", lambda env: "")
    assert preview.kitty_env_hint({"KITTY_WINDOW_ID": "1"})
    assert preview.kitty_env_hint({"GHOSTTY_RESOURCES_DIR": "/x"})
    assert preview.kitty_env_hint({"TERM": "xterm-kitty"})
    assert preview.kitty_env_hint({"TERM": "xterm-ghostty"})
    assert preview.kitty_env_hint({"TERM_PROGRAM": "ghostty"})
    assert preview.kitty_env_hint({"TERM_PROGRAM": "WezTerm"})
    assert not preview.kitty_env_hint({"TERM": "xterm-256color"})
    assert preview._tmux_client_term({}) == ""


def test_build_render_bytes_explicit_geometry(preview):
    png = make_png(2, 2)
    out = preview.build_render_bytes(
        png,
        cols=3,
        rows=2,
        image_id=0x10203,
        passthrough="none",
        newline=True,
    )
    assert b"\x1b_G" in out and b"c=3,r=2" in out
    assert preview.PLACEHOLDER.encode() in out
    assert b"\x1b[38;2;1;2;3m" in out
    assert out.endswith(b"\n")
    out_no_nl = preview.build_render_bytes(
        png, cols=1, rows=1, image_id=1, passthrough="none", newline=False
    )
    assert not out_no_nl.endswith(b"\n")
    with pytest.raises(ValueError):
        preview.build_render_bytes(png, cols=1, rows=1, chunk_size=0)


def test_tmux_cell_size_and_passthrough_probe(preview, monkeypatch):
    monkeypatch.delenv("TMUX", raising=False)
    assert preview._tmux_cell_size() is None
    monkeypatch.setenv("TMUX", "x")
    monkeypatch.setattr(preview.subprocess, "run", lambda *a, **k: SimpleNamespace(stdout="8 16\n"))
    assert preview._tmux_cell_size() == (8, 16)
    monkeypatch.setattr(preview.subprocess, "run", lambda *a, **k: SimpleNamespace(stdout="8 x\n"))
    assert preview._tmux_cell_size() is None
    monkeypatch.setattr(preview.subprocess, "run", lambda *a, **k: SimpleNamespace(stdout="0 16\n"))
    assert preview._tmux_cell_size() is None
    monkeypatch.setattr(
        preview.subprocess, "run", lambda *a, **k: (_ for _ in ()).throw(OSError("no tmux"))
    )
    assert preview._tmux_cell_size() is None

    monkeypatch.setattr(preview.subprocess, "run", lambda *a, **k: SimpleNamespace(stdout="on\n"))
    assert preview._tmux_passthrough_enabled() is True
    monkeypatch.setattr(preview.subprocess, "run", lambda *a, **k: SimpleNamespace(stdout="off\n"))
    assert preview._tmux_passthrough_enabled() is False
    monkeypatch.setattr(
        preview.subprocess, "run", lambda *a, **k: (_ for _ in ()).throw(OSError("no tmux"))
    )
    assert preview._tmux_passthrough_enabled() is None


def test_ioctl_winsize_and_geometry_decisions(preview, monkeypatch):
    monkeypatch.setattr(
        preview, "fcntl", SimpleNamespace(ioctl=lambda *a: struct.pack("HHHH", 24, 80, 800, 400))
    )
    monkeypatch.setattr(preview, "termios", SimpleNamespace(TIOCGWINSZ=0))
    assert preview._ioctl_winsize(1) == (24, 80, 800, 400)
    monkeypatch.setattr(
        preview, "fcntl", SimpleNamespace(ioctl=lambda *a: (_ for _ in ()).throw(OSError("tty")))
    )
    assert preview._ioctl_winsize(1) is None

    monkeypatch.setattr(preview, "_ioctl_winsize", lambda fd: None)
    assert preview._geometry_from_fileno(1, cell_width_px=None, cell_height_px=None) is None
    monkeypatch.setattr(preview, "_ioctl_winsize", lambda fd: (0, 80, 800, 400))
    assert preview._geometry_from_fileno(1, cell_width_px=None, cell_height_px=None) is None
    monkeypatch.setattr(preview, "_ioctl_winsize", lambda fd: (24, 80, 800, 400))
    assert preview._geometry_from_fileno(
        1, cell_width_px=None, cell_height_px=None
    ) == preview.TerminalGeometry(80, 24, 10, 16)
    assert preview._geometry_from_fileno(
        1, cell_width_px=7, cell_height_px=9
    ) == preview.TerminalGeometry(80, 24, 7, 9)
    monkeypatch.setattr(preview, "_ioctl_winsize", lambda fd: (24, 80, 0, 0))
    monkeypatch.setattr(preview, "_tmux_cell_size", lambda: (6, 12))
    assert preview._geometry_from_fileno(
        1, cell_width_px=None, cell_height_px=None
    ) == preview.TerminalGeometry(80, 24, 6, 12)
    monkeypatch.setattr(preview, "_tmux_cell_size", lambda: None)
    assert preview._geometry_from_fileno(1, cell_width_px=None, cell_height_px=None) is None


def test_get_terminal_geometry_fallback_and_tty(preview, monkeypatch):
    geom = preview.TerminalGeometry(80, 24, 10, 20)
    monkeypatch.setattr(preview, "_geometry_from_fileno", lambda *a, **k: geom)
    assert preview.get_terminal_geometry(1) == geom

    calls = iter([None, geom])

    def fake_geom(*a, **k):
        return next(calls)

    class FakeTTY:
        def __enter__(self):
            return self

        def __exit__(self, *a):
            return False

        def fileno(self):
            return 9

    monkeypatch.setattr(preview, "_geometry_from_fileno", fake_geom)
    monkeypatch.setattr(builtins, "open", lambda *a, **k: FakeTTY())
    assert preview.get_terminal_geometry(1) == geom

    monkeypatch.setattr(preview, "_geometry_from_fileno", lambda *a, **k: None)
    monkeypatch.setattr(
        preview.shutil,
        "get_terminal_size",
        lambda fallback=None: SimpleNamespace(columns=70, lines=20),
    )
    assert preview.get_terminal_geometry(
        1, cell_width_px=8, cell_height_px=16
    ) == preview.TerminalGeometry(70, 20, 8, 16)
    with pytest.raises(RuntimeError):
        preview.get_terminal_geometry(1)


def test_warn_passthrough_once(preview, monkeypatch, capsys):
    monkeypatch.setattr(preview, "_warned_passthrough", False)
    monkeypatch.setattr(preview, "_tmux_passthrough_enabled", lambda: True)
    preview._warn_passthrough_off()
    assert capsys.readouterr().err == ""

    monkeypatch.setattr(preview, "_tmux_passthrough_enabled", lambda: False)
    preview._warn_passthrough_off()
    err = capsys.readouterr().err
    assert "allow-passthrough" in err
    preview._warn_passthrough_off()
    assert capsys.readouterr().err == ""


def test_fallback_prints_mime_or_path(preview, monkeypatch, capsys):
    monkeypatch.setattr(
        preview.subprocess, "run", lambda *a, **k: SimpleNamespace(stdout="image/png\n")
    )
    preview._fallback("/tmp/x.png")
    assert capsys.readouterr().out.strip() == "image/png"

    monkeypatch.setattr(
        preview.subprocess, "run", lambda *a, **k: (_ for _ in ()).throw(OSError("no file"))
    )
    preview._fallback("/tmp/x.png")
    assert capsys.readouterr().out.strip() == "/tmp/x.png"


def test_main_handles_missing_non_kitty_and_kitty_render(preview, monkeypatch, tmp_path, capsys):
    assert preview.main([str(tmp_path / "missing.png")]) == 0
    assert preview.main([""]) == 0

    image = tmp_path / "a.png"
    png = make_png(10, 10)
    image.write_bytes(png)
    called = []
    monkeypatch.setattr(preview, "_fallback", lambda path: called.append(path))
    monkeypatch.setattr(preview, "kitty_env_hint", lambda env=None: False)
    assert preview.main([str(image)]) == 0
    assert called == [str(image)]

    monkeypatch.setattr(preview, "kitty_env_hint", lambda env=None: True)
    monkeypatch.setattr(
        preview, "get_terminal_geometry", lambda fd: preview.TerminalGeometry(80, 24, 10, 20)
    )
    monkeypatch.setattr(preview.image_cache, "get_png_bytes", lambda *a, **k: png)
    buf = io.BytesIO()
    monkeypatch.setattr(preview.sys, "stdout", SimpleNamespace(buffer=buf))
    monkeypatch.setenv("FZF_PREVIEW_COLUMNS", "bad")
    monkeypatch.setenv("FZF_PREVIEW_LINES", "0")
    assert preview.main([str(image)]) == 0
    assert b"\x1b_G" in buf.getvalue() and preview.PLACEHOLDER.encode() in buf.getvalue()

    called.clear()
    monkeypatch.setattr(
        preview.image_cache,
        "get_png_bytes",
        lambda *a, **k: (_ for _ in ()).throw(RuntimeError("bad")),
    )
    assert preview.main([str(image)]) == 0
    assert called == [str(image)]


def test_fcntl_missing_and_malformed_tmux_cell_size(preview, monkeypatch):
    monkeypatch.setattr(preview, "fcntl", None)
    assert preview._ioctl_winsize(1) is None

    monkeypatch.setenv("TMUX", "x")
    monkeypatch.setattr(
        preview.subprocess, "run", lambda *a, **k: SimpleNamespace(stdout="8 16 3\n")
    )
    assert preview._tmux_cell_size() is None


def test_tmux_client_term_success_failure_and_default_env(preview, monkeypatch):
    monkeypatch.setenv("TMUX", "1")
    monkeypatch.setattr(
        preview.subprocess, "run", lambda *a, **k: SimpleNamespace(stdout="xterm-ghostty\n")
    )
    assert preview._tmux_client_term({"TMUX": "1"}) == "xterm-ghostty"
    assert preview.kitty_env_hint({"TMUX": "1"})
    monkeypatch.setattr(
        preview.subprocess, "run", lambda *a, **k: (_ for _ in ()).throw(OSError("no tmux"))
    )
    assert preview._tmux_client_term({"TMUX": "1"}) == ""

    monkeypatch.delenv("TMUX", raising=False)
    monkeypatch.setenv("TERM", "xterm-256color")
    monkeypatch.delenv("TERM_PROGRAM", raising=False)
    monkeypatch.delenv("KITTY_WINDOW_ID", raising=False)
    monkeypatch.delenv("GHOSTTY_RESOURCES_DIR", raising=False)
    assert preview.kitty_env_hint() is False


def test_terminal_geometry_swallows_tty_open_error(preview, monkeypatch):
    monkeypatch.setattr(preview, "_geometry_from_fileno", lambda *a, **k: None)
    monkeypatch.setattr(builtins, "open", lambda *a, **k: (_ for _ in ()).throw(OSError("no tty")))
    monkeypatch.setattr(
        preview.shutil,
        "get_terminal_size",
        lambda fallback=None: SimpleNamespace(columns=70, lines=20),
    )
    assert preview.get_terminal_geometry(
        1, cell_width_px=8, cell_height_px=16
    ) == preview.TerminalGeometry(70, 20, 8, 16)


def test_build_render_bytes_reads_stream_geometry_and_main_bad_lines(
    preview, monkeypatch, tmp_path, capsys
):
    buf = io.BytesIO()
    with tempfile.TemporaryFile() as stream:
        monkeypatch.setattr(
            preview,
            "get_terminal_geometry",
            lambda fd, **k: preview.TerminalGeometry(80, 24, 10, 20),
        )
        out = preview.build_render_bytes(make_png(100, 100), out=stream, passthrough="none")
    assert b"\x1b_G" in out and b"c=10,r=5" in out

    image = tmp_path / "a.png"
    png = make_png(10, 10)
    image.write_bytes(png)
    monkeypatch.setattr(preview, "kitty_env_hint", lambda env=None: True)
    monkeypatch.setattr(preview.image_cache, "get_png_bytes", lambda *a, **k: png)
    monkeypatch.setattr(preview.sys, "stdout", SimpleNamespace(buffer=buf))
    monkeypatch.setenv("FZF_PREVIEW_COLUMNS", "80")
    monkeypatch.setenv("FZF_PREVIEW_LINES", "bad")
    assert preview.main([str(image)]) == 0
    assert b"\x1b_G" in buf.getvalue()
