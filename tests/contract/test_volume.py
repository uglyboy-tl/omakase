"""音量：后端探测顺序（wpctl → pactl → amixer）、静音语义、步进来源、指示条数值。

三个后端全部是 stub：这台机器上有真的 wpctl，忘了 stub 就会真的静音。
"""

from __future__ import annotations

import pytest

from support.omakase import Sandbox

# 指示条走 notify-send，需要图形会话；没有会话时它退回 stdout（另一条路径，单独有用例）
SESSION = {"DISPLAY": ":0"}


def wpctl_stub(script, box: Sandbox, percent: int, muted: bool = False):
    """有状态的假 wpctl：读 `state` 文件，set 时改回去，这样才能断言「步进之后」的结果。"""
    state = box.home / "wpctl.state"
    state.write_text(f"{percent}\n{1 if muted else 0}\n")
    body = f"""
{{ read -r vol; read -r muted; }} < {state}
case "$1" in
  get-volume)
    printf 'Volume: %d.%02d%s\\n' $((vol / 100)) $((vol % 100)) "$([ "$muted" = 1 ] && printf ' [MUTED]')"
    ;;
  set-volume)
    arg="$3"; sign="${{arg: -1}}"; num="${{arg%?}}"; num="${{num%\\%}}"
    [ "$sign" = "-" ] && vol=$((vol - num)) || vol=$((vol + num))
    [ "$vol" -gt 100 ] && vol=100
    [ "$vol" -lt 0 ] && vol=0
    printf '%s\\n%s\\n' "$vol" "$muted" > {state}
    ;;
  set-mute)
    case "$3" in toggle) muted=$((1 - muted)) ;; 0 | 1) muted="$3" ;; esac
    printf '%s\\n%s\\n' "$vol" "$muted" > {state}
    ;;
esac
printf 'wpctl %s\\n' "$*" >> {box.calls}
"""
    script("wpctl", body)


def test_wpctl_is_preferred_and_unmutes_first(script, run, box: Sandbox):
    wpctl_stub(script, box, 30, muted=True)
    run("volume", "up", env=SESSION).assert_rc(0)
    calls = box.called()
    # 先解静音再步进：不然「按了音量键还是没声音」
    assert any("set-mute" in call and call.endswith(" 0") for call in calls), calls
    assert "wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%+" in calls, calls
    # 指示条数值是步进后的结果
    osd = [call for call in calls if call.startswith("notify-send")]
    assert osd and "int:value:35" in osd[-1], calls


def test_wpctl_mute_toggles(script, run, box: Sandbox):
    wpctl_stub(script, box, 40)
    run("volume", "mute", env=SESSION).assert_rc(0)
    assert "wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle" in box.called(), box.called()
    # 静音后指示条文案换成「已静音」，数值仍是当前百分比
    osd = [call for call in box.called() if call.startswith("notify-send")]
    assert osd and "已静音" in osd[-1] and "int:value:40" in osd[-1], box.called()


def test_step_comes_from_config(run, box: Sandbox, script):
    box.write_conf("volume_step=7\n")
    wpctl_stub(script, box, 30)
    run("volume", "down").assert_rc(0)
    assert "wpctl set-volume @DEFAULT_AUDIO_SINK@ 7%-" in box.called(), box.called()


def test_bad_step_falls_back_to_five(run, box: Sandbox, script):
    box.write_conf("volume_step=abc\n")
    wpctl_stub(script, box, 30)
    run("volume", "up").assert_rc(0)
    assert "wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%+" in box.called(), box.called()


def test_volume_over_100_displays_as_100(run, box: Sandbox, script):
    wpctl_stub(script, box, 98)
    run("volume", "up", env=SESSION).assert_rc(0)
    osd = [call for call in box.called() if call.startswith("notify-send")]
    assert osd and "int:value:100" in osd[-1], box.called()


def test_pactl_fallback(script, run, box: Sandbox):
    script(
        "pactl",
        f"""case "$1" in
  get-sink-volume) echo "Volume: front-left: 65536 /  45% / -20.00 dB,   front-right: 65536 / 45% / -20.00 dB" ;;
  get-sink-mute) echo "Mute: no" ;;
esac
printf 'pactl %s\\n' "$*" >> {box.calls}
""",
    )
    run("volume", "up", env=box.bare_env("wpctl", "amixer")).assert_rc(0)
    calls = box.called()
    assert "pactl set-sink-mute @DEFAULT_SINK@ 0" in calls, calls
    assert "pactl set-sink-volume @DEFAULT_SINK@ +5%" in calls, calls


def test_amixer_fallback(script, run, box: Sandbox):
    script(
        "amixer",
        f"""case "$1" in
  sget) printf '  Front Left: Playback 40 [60%%] [-13.00dB] [on]\\n' ;;
esac
printf 'amixer %s\\n' "$*" >> {box.calls}
""",
    )
    run("volume", "down", env=box.bare_env("wpctl", "pactl")).assert_rc(0)
    calls = box.called()
    assert "amixer -q sset Master unmute" in calls, calls
    assert "amixer -q sset Master 5%-" in calls, calls


def test_no_usable_backend_exits_1(run, box: Sandbox):
    # PATH 里连真 wpctl 都没有，三个后端都不存在
    env = box.bare_env("wpctl", "pactl", "amixer")
    r = run("volume", "up", env=env).assert_rc(1)
    assert "后端都没法用" in r.err, r
    assert not [c for c in box.called() if c.startswith("notify-send")], "读不出数值时不该弹指示条"


def test_configured_backend_is_used(script, run, box: Sandbox):
    script("wpctl", f'printf "wpctl %s\\n" "$*" >> {box.calls}\n')
    script(
        "pactl",
        f"""case "$1" in
  get-sink-volume) echo "Volume: front-left: 65536 / 45% / -20.00 dB" ;;
  get-sink-mute) echo "Mute: no" ;;
esac
printf 'pactl %s\\n' "$*" >> {box.calls}
""",
    )
    box.write_conf("volume_backend=pactl\n")
    run("volume", "up").assert_rc(0)
    calls = box.called()
    assert any(call.startswith("pactl set-sink-volume") for call in calls), calls
    assert not any(call.startswith("wpctl ") for call in calls), calls


@pytest.mark.parametrize("action", ["up", "down", "mute"])
def test_missing_action_never_touches_audio(run, box: Sandbox, action: str):
    """每个动作在没后端时都只报错、不崩（降级链的最后一级）。"""
    env = box.bare_env("wpctl", "pactl", "amixer")
    run("volume", action, env=env).assert_rc(1).assert_no_crash()
