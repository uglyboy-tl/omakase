"""sys-session --watch / 重跑函数：用可替换的探测函数驱动循环，不碰真 X。

循环依赖真实 X socket 的长等待，CLI 无法在单测里稳定触发重建，因此这里直接覆写
`_wait_ready` / `_wm_id` / `_x_inode` 等内部探测点来驱动状态转移；改名时同步更新本文件。
"""

from __future__ import annotations

from support.omakase import Sandbox


def test_watch_retries_then_exits_when_session_does_not_come_back(sh, box: Sandbox, script):
    script("xprop", "exit 0\n")
    calls = box.home / "waits"
    code = f"""import sys-session
_wait_ready() {{
  printf '%s\\n' "$*" >> {calls}
  if [ "$1" = 60 ]; then
    [ -f {box.home}/tried ] && return 0
    touch {box.home}/tried
    return 1
  fi
  return 1
}}
_wm_id() {{ printf '0xabc'; }}
_x_inode() {{
  n=$(cat {box.home}/inode-n 2> /dev/null || printf 0)
  n=$((n + 1))
  printf '%s\n' "$n" > {box.home}/inode-n
  if [ "$n" -eq 1 ]; then printf 111; else printf 222; fi
}}
_session_watch
"""
    sh(code).assert_rc(0)
    waits = calls.read_text().splitlines()
    assert waits[0] == "60 wm" and waits[1] == "60 wm", waits
    assert waits[2] == "300 wm", waits
    log = (box.state / "omakase" / "logs" / "session-watch.log").read_text()
    assert "等 X / 窗口管理器超时（60s），重试" in log, log
    assert "已连上 X（inode=111，wm=0xabc）" in log, log
    assert "X 重建（inode 111 消失）" in log, log
    assert "会话 300s 内没有恢复（多半已注销），退出" in log, log


def test_restart_session_logs_success_and_failure(sh, box: Sandbox, script):
    sh("import sys-session\n_restart_session").assert_rc(0)
    log = box.state / "omakase" / "logs" / "session-watch.log"
    assert "重跑会话初始化" in log.read_text()
    assert any("systemctl --user restart omakase-session.service" in c for c in box.called())

    script("systemctl", "exit 1\n")
    sh("import sys-session\n_restart_session").assert_rc(0)
    text = log.read_text()
    assert "重跑失败" in text, text
