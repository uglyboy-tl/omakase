"""蓝牙插件的 polybar 状态行：三种形态 + 缺 bluetoothctl 时的拒绝执行。

`--status` 每 10 秒被 polybar 调一次，是最热的一条路径；菜单交互也只走 stub 与假 rofi 的黑盒路径。
"""

from __future__ import annotations

from support.fakes import fake_rofi
from support.omakase import Sandbox

OFF = "\uf294"
ON_IDLE = "\uf293"


def bluetoothctl_stub(
    script,
    box: Sandbox,
    *,
    powered: bool,
    devices: list[tuple[str, str, bool]],
    discovering: bool = False,
) -> None:
    """devices: (mac, alias, connected)。每个设备的 info 各写一个文件，避免在 stub 里解析。"""
    show = box.home / "bt-show"
    show.write_text(
        "Controller XX\n"
        f"\tPowered: {'yes' if powered else 'no'}\n"
        f"\tDiscovering: {'yes' if discovering else 'no'}\n"
        "\tPairable: no\n\tDiscoverable: no\n"
    )
    listing = box.home / "bt-devices"
    listing.write_text("".join(f"Device {mac} {alias}\n" for mac, alias, _ in devices))
    # `bluetoothctl devices <属性>` 的过滤结果（bluez 自带）：MAC→属性，按行给 stub 用
    props = box.home / "bt-props"
    # 属性过滤结果：菜单用 Paired/Connected，status 只用 Connected
    props.write_text(
        "".join(f"Paired {mac} {alias}\n" for mac, alias, _ in devices)
        + "".join(f"Connected {mac} {alias}\n" for mac, alias, connected in devices if connected)
    )
    for mac, alias, connected in devices:
        (box.home / f"bt-{mac.replace(':', '')}").write_text(
            f"Device {mac}\n\tName: {alias}\n\tAlias: {alias}\n"
            f"\tPaired: yes\n\tConnected: {'yes' if connected else 'no'}\n"
        )
    script(
        "bluetoothctl",
        f"""case "$1" in
  show) cat {show} ;;
  devices)
    if [ -n "${{2:-}}" ]; then
      awk -v p="$2" '$1 == p {{ printf "Device %s %s\\n", $2, $3 }}' {props}
    else
      cat {listing}
    fi
    ;;
  info)
    f={box.home}/bt-$(printf '%s' "$2" | tr -d ':')
    [ -f "$f" ] && cat "$f" || exit 1
    ;;
esac
printf 'bluetoothctl %s\\n' "$*" >> {box.calls}
""",
    )


def test_status_when_powered_off(script, run, box: Sandbox):
    bluetoothctl_stub(script, box, powered=False, devices=[])
    r = run("plugin", "run", "bluetooth", "--status").assert_rc(0)
    assert r.out.strip() == OFF, r


def test_status_when_on_but_nothing_connected(script, run, box: Sandbox):
    bluetoothctl_stub(script, box, powered=True, devices=[("AA:BB:CC:DD:EE:01", "耳机", False)])
    r = run("plugin", "run", "bluetooth", "--status").assert_rc(0)
    assert r.out.strip() == ON_IDLE, r


def test_status_lists_connected_devices(script, run, box: Sandbox):
    bluetoothctl_stub(
        script,
        box,
        powered=True,
        devices=[
            ("AA:BB:CC:DD:EE:01", "耳机", True),
            ("AA:BB:CC:DD:EE:02", "键盘", False),
            ("AA:BB:CC:DD:EE:03", "鼠标", True),
        ],
    )
    r = run("plugin", "run", "bluetooth", "--status").assert_rc(0)
    assert r.out.strip() == f"{ON_IDLE} 耳机,鼠标", r


def test_status_spawns_independent_of_device_count(script, run, box: Sandbox):
    """每 10 秒的轮询路径：bluetoothctl 调用数必须与设备数无关（show + Connected 共 2 次）。"""
    devices = [(f"AA:BB:CC:DD:EE:0{i}", f"设备{i}", i % 2 == 0) for i in range(1, 6)]
    bluetoothctl_stub(script, box, powered=True, devices=devices)
    run("plugin", "run", "bluetooth", "--status").assert_rc(0)
    calls = [call for call in box.called() if call.startswith("bluetoothctl")]
    assert calls == [
        "bluetoothctl show",
        "bluetoothctl devices Connected",
    ], calls


def test_menu_queries_show_and_device_filters_once(script, run, box: Sandbox):
    """点开菜单：适配器四个状态共用一次 show，设备列表直接读 Paired，不再重复 devices。"""
    bluetoothctl_stub(
        script,
        box,
        powered=True,
        devices=[
            ("AA:BB:CC:DD:EE:01", "耳机", True),
            ("AA:BB:CC:DD:EE:02", "键盘", False),
        ],
    )
    items = fake_rofi(box)
    run("plugin", "run", "bluetooth", env={"DISPLAY": ":0"}).assert_rc(0)
    calls = [call for call in box.called() if call.startswith("bluetoothctl")]
    assert calls == [
        "bluetoothctl show",
        "bluetoothctl devices Connected",
        "bluetoothctl devices Paired",
    ], calls
    menu = items.read_text()
    assert "✓ 耳机" in menu and "  键盘" in menu, menu
    assert "适配器：关闭" in menu and "扫描：10 秒" in menu, menu


def test_status_does_not_read_config(script, run, box: Sandbox):
    """--status 是 10 秒一次的轮询路径，不许在这条路上读配置/起子进程做重活。

    这里用「配置里有非法值时 status 仍然正常」间接锁定：它压根没读那几个键。
    """
    box.write_conf("bluetooth_scan_seconds=not-a-number\n")
    bluetoothctl_stub(script, box, powered=True, devices=[])
    run("plugin", "run", "bluetooth", "--status").assert_rc(0)


def test_missing_bluetoothctl_refuses_to_run(run, box: Sandbox):
    """requires=bluetoothctl：没装就明确拒绝，而不是跑一半报错。"""
    r = run("plugin", "run", "bluetooth", "--status", env=box.bare_env("bluetoothctl")).assert_rc(1)
    assert "缺依赖" in r.out + r.err, r


def test_menu_power_toggles_adapter(script, run, box: Sandbox):
    bluetoothctl_stub(script, box, powered=True, devices=[])
    fake_rofi(box, picks=["适配器：关闭", None])
    run("plugin", "run", "bluetooth", env={"DISPLAY": ":0"}).assert_rc(0)
    calls = box.called()
    assert "bluetoothctl power off" in calls, calls


def test_menu_scan_starts_with_configured_timeout(script, run, box: Sandbox):
    bluetoothctl_stub(script, box, powered=True, devices=[])
    box.write_conf("bluetooth_scan_seconds=15\n")
    fake_rofi(box, picks=["扫描：15 秒", None])
    run("plugin", "run", "bluetooth", env={"DISPLAY": ":0"}).assert_rc(0)
    assert "bluetoothctl --timeout 15 scan on" in box.called(), box.called()


def test_device_menu_connects_unconnected_device(script, run, box: Sandbox):
    mac = "AA:BB:CC:DD:EE:02"
    bluetoothctl_stub(script, box, powered=True, devices=[(mac, "键盘", False)])
    fake_rofi(box, picks=["键盘", "连接", None, None])
    run("plugin", "run", "bluetooth", env={"DISPLAY": ":0"}).assert_rc(0)
    assert f"bluetoothctl connect {mac}" in box.called(), box.called()


def test_device_menu_removes_paired_device(script, run, box: Sandbox):
    mac = "AA:BB:CC:DD:EE:03"
    bluetoothctl_stub(script, box, powered=True, devices=[(mac, "鼠标", False)])
    fake_rofi(box, picks=["鼠标", "移除配对", None, None])
    run("plugin", "run", "bluetooth", env={"DISPLAY": ":0"}).assert_rc(0)
    assert f"bluetoothctl remove {mac}" in box.called(), box.called()
