"""audio-output 插件：两套后端的输出解析与 set-default 调用。"""

from __future__ import annotations

PRELUDE = 'source "$OMAKASE_HOME/plugins/audio-output/audio-output"\n'

WPCTL_STATUS = """Audio
 ├─ Devices:
 │      49. TU116 High Definition Audio Controller [alsa]
 │
 ├─ Sinks:
 │      40. 内置音频 Digital Stereo (IEC958) [vol: 0.40]
 │  *   55. Redmi 电脑音箱 Analog Stereo    [vol: 0.60]
 │      66. TU116 Video HDMI Digital Stereo [vol: 0.40]
 │
 ├─ Sources:
 │  *   56. Redmi 电脑音箱 Analog Stereo [vol: 0.74]
 │
 ├─ Filters:
 │
 └─ Streams:

Video
 ├─ Devices:
"""


def test_parse_wpctl_status_reads_only_sinks(sh):
    out = sh(
        PRELUDE
        + "parse_wpctl_status <<'EOF'\n"
        + WPCTL_STATUS
        + """EOF
printf '%s\\n' "${SINK_IDS[*]}"
printf '%s\\n' "${SINK_NAMES[*]}"
printf '%s\\n' "$SINK_DEFAULT"
"""
    ).assert_rc(0)
    lines = out.out.splitlines()
    assert lines[0] == "40 55 66", out
    assert (
        lines[1]
        == "内置音频 Digital Stereo (IEC958) Redmi 电脑音箱 Analog Stereo TU116 Video HDMI Digital Stereo"
    ), out
    assert lines[2] == "55", out


def test_parse_pactl_sinks_and_default(sh):
    out = sh(
        PRELUDE
        + "parse_pactl_sinks alsa_output.bar <<'EOF'\n"
        + "54\talsa_output.foo\tPipeWire\ts16le 2ch 48000Hz\tRUNNING\n"
        + "55\talsa_output.bar\tPipeWire\ts16le 2ch 48000Hz\tSUSPENDED\n"
        + """EOF
printf '%s\\n' "${SINK_IDS[*]}"
printf '%s\\n' "${SINK_NAMES[*]}"
printf '%s\\n' "$SINK_DEFAULT"
"""
    ).assert_rc(0)
    lines = out.out.splitlines()
    assert lines == [
        "54 55",
        "alsa_output.foo alsa_output.bar",
        "55",
    ], out


def test_set_sink_dispatches_to_backend(sh, box):
    box.stub("wpctl")
    box.stub("pactl")
    sh(
        PRELUDE
        + """SINK_IDS=(40 55)
SINK_NAMES=(内置 Redmi)
BACKEND=wpctl
set_sink 1
BACKEND=pactl
set_sink 0
"""
    ).assert_rc(0)
    calls = box.called()
    assert "wpctl set-default 55" in calls, calls
    assert "pactl set-default-sink 内置" in calls, calls
