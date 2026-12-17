"""wifi 插件：nmcli 设备探测与网络列表解析（不弹 rofi）。"""

from __future__ import annotations

PRELUDE = 'source "$OMAKASE_HOME/plugins/wifi/wifi"\n'


def test_parse_wifi_list_dedupes_by_ssid_keeping_first(sh):
    out = sh(
        PRELUDE
        + """SSIDS=()
INUSE=()
parse_wifi_list <<'EOF'
*:Foo:80
 :Foo:40
 :Bar:30
 :隐藏:10
 :A\\:B:20
EOF
printf '%s\\n' "${SSIDS[@]}"
printf '[%s]\\n' "${INUSE[@]}"
"""
    ).assert_rc(0)
    lines = out.out.splitlines()
    assert lines == ["Foo", "Bar", "隐藏", "A:B", "[*]", "[]", "[]", "[]"], out


def test_find_wifi_device_picks_wifi_not_ethernet(sh, box):
    box.stub(
        "nmcli",
        output="lo:loopback\neno1:ethernet\nwlan0:wifi\n",
    )
    out = sh(PRELUDE + "find_wifi_device && printf '%s\\n' \"$WDEV\"").assert_rc(0)
    assert out.out.strip() == "wlan0", out


def test_find_wifi_device_fails_without_wireless(sh, box):
    box.stub("nmcli", output="lo:loopback\neno1:ethernet\n")
    r = sh(PRELUDE + "find_wifi_device")
    assert r.rc == 1, r
