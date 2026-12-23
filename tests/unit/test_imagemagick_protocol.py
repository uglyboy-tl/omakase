"""lib/sys/imagemagick.sh：magick/convert 探测、doctor 与执行。"""

from __future__ import annotations

from support.omakase import Sandbox

PRELUDE = "import sys/imagemagick\n"


def test_imagemagick_available_prefers_magick_and_runs(sh, box: Sandbox, script):
    env = box.bare_env("magick", "convert")
    r = sh(PRELUDE + "sys_imagemagick_available", env=env).assert_rc(1)
    r = sh(PRELUDE + "sys_imagemagick_doctor", env=env).assert_rc(0)
    assert "check\tbad\t缺少 ImageMagick" in r.out, r

    script("convert", "exit 0\n")
    r = sh(PRELUDE + "sys_imagemagick_available && printf '%s' \"$IMAGEMAGICK_BIN\"", env=env)
    r.assert_rc(0)
    assert r.out == "convert", r

    script(
        "magick",
        f"""printf 'magick %s\n' "$*" >> {box.calls}
printf x > "$4"
""",
    )
    sh(
        PRELUDE + "sys_imagemagick_run -size 10x10 xc:white out.png",
        env=env,
    ).assert_rc(0)
    assert any(call.startswith("magick -size 10x10") for call in box.called()), box.called()
    r = sh(PRELUDE + "sys_imagemagick_doctor", env=env).assert_rc(0)
    assert "check\tok\tImageMagick 可用（magick）" in r.out, r
