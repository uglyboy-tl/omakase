#!/usr/bin/env python3
"""calendar_view.py - 月历插件：月历弹出（状态栏 date 模块点击时调用），Esc 关闭。

文件名不能叫 calendar.py：脚本所在目录会进 sys.path[0]，会遮住标准库的 calendar。
输出交给 rofi，取到选中行时返回 selected_index。
"""

import calendar
import datetime
import locale
import os
import subprocess
import sys

CONFIG_HOME = os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config")
THEME = os.path.join(CONFIG_HOME, "rofi", "plugins", "calendar", "calendar.rasi")

WEEKDAYS = ["Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"]
OUT_MARK = "·"
BLANK = " "
WIDTH = 440  # 与 calendar.rasi 里 window 的宽度一致

PREV_YEAR, PREV_MONTH, TODAY, NEXT_MONTH, NEXT_YEAR = "«", "‹", "󰃭", "›", "»"
TOOLBAR = [PREV_YEAR, PREV_MONTH, BLANK, TODAY, BLANK, NEXT_MONTH, NEXT_YEAR]

BUTTONS = {PREV_YEAR, PREV_MONTH, NEXT_MONTH, NEXT_YEAR, TODAY}


def month_grid(year, month):
    """构造月历网格，返回 (entries, rows, today_index)；rofi listview 按列优先填充故按列生成。"""
    weeks = calendar.Calendar(firstweekday=0).monthdatescalendar(year, month)
    rows = len(weeks) + 2

    entries = []
    for col in range(7):
        entries.append(TOOLBAR[col])
        entries.append(WEEKDAYS[col])
        for week in weeks:
            d = week[col]
            entries.append(str(d.day) if d.month == month else OUT_MARK)

    today = datetime.date.today()
    target = min(today.day, calendar.monthrange(year, month)[1])
    selected_index = None
    for w, week in enumerate(weeks):
        for col, d in enumerate(week):
            if d.month == month and d.day == target:
                selected_index = col * rows + 2 + w
    return entries, rows, selected_index


def popup_args():
    """弹窗位置：以点击的 date 模块为中心展开，太靠边由 ui-popup 夹回屏内。

    见 lib/ui-popup.sh；取不到时返回空表，rofi 落回主题里的默认位置，不致于不弹。
    """
    try:
        proc = subprocess.run(
            [
                "omakase",
                "ui-popup",
                "--width",
                str(WIDTH),
                "--side",
                "right",
                "--argv",
            ],
            text=True,
            capture_output=True,
        )
    except OSError:
        return []
    return [line for line in proc.stdout.splitlines() if line.strip()]


def run_rofi(prompt, entries, rows, selected_row):
    cmd = [
        "rofi",
        "-dmenu",
        "-no-custom",
        "-theme",
        THEME,
        "-theme-str",
        f"listview {{ lines: {rows}; }}",
        "-p",
        prompt,
        "-selected-row",
        str(selected_row or 0),
        "-a",
        ",".join(str(c * rows) for c in range(7) if TOOLBAR[c] != BLANK),
        "-kb-cancel",
        "Escape",
        "-kb-primary-paste",
        "",
        "-kb-secondary-paste",
        "",
        "-kb-clear-line",
        "",
        "-kb-move-front",
        "",
        "-kb-move-end",
        "",
        "-kb-move-char-back",
        "Control+b",
        "-kb-move-char-forward",
        "Control+f",
        "-kb-remove-word-back",
        "",
        "-kb-remove-word-forward",
        "",
        "-kb-remove-char-back",
        "",
        "-kb-remove-char-forward",
        "",
        "-kb-remove-to-eol",
        "",
        "-kb-remove-to-sol",
        "",
        "-kb-accept-entry",
        "",
        "-kb-accept-custom",
        "",
        "-kb-accept-alt",
        "",
        "-kb-delete-entry",
        "",
        "-kb-row-up",
        "",
        "-kb-row-down",
        "",
        "-kb-row-tab",
        "",
        "-kb-row-first",
        "",
        "-kb-row-last",
        "",
        "-kb-row-select",
        "",
        "-kb-page-prev",
        "",
        "-kb-page-next",
        "",
        "-kb-mode-next",
        "",
        "-kb-mode-previous",
        "",
        "-kb-mode-complete",
        "",
        "-kb-custom-1",
        "Left",
        "-kb-custom-2",
        "Right",
        "-kb-custom-3",
        "bracketleft",
        "-kb-custom-4",
        "bracketright",
        "-kb-custom-5",
        "Control+t",
    ]
    cmd += popup_args()
    proc = subprocess.run(cmd, input="\n".join(entries), text=True, capture_output=True)
    return proc.returncode, proc.stdout.strip()


def prev_month(view):
    return (view - datetime.timedelta(days=1)).replace(day=1)


def next_month(view):
    return (view + datetime.timedelta(days=32)).replace(day=1)


def main():
    try:
        locale.setlocale(locale.LC_TIME, "")
    except locale.Error:
        pass

    today = datetime.date.today()
    view = today.replace(day=1)

    while True:
        entries, rows, selected_row = month_grid(view.year, view.month)
        code, chosen = run_rofi(view.strftime("%Y 年 %m 月"), entries, rows, selected_row)

        if code == 1:  # Esc
            return
        if code == 10 or chosen == PREV_MONTH:  # ← / ‹
            view = prev_month(view)
        elif code == 11 or chosen == NEXT_MONTH:  # → / ›
            view = next_month(view)
        elif code == 12 or chosen == PREV_YEAR:  # [ / «
            view = view.replace(year=view.year - 1)
        elif code == 13 or chosen == NEXT_YEAR:  # ] / »
            view = view.replace(year=view.year + 1)
        elif code == 14 or chosen == TODAY:  # Ctrl+t / 󰃭
            view = today.replace(day=1)
        elif code == 0 and chosen.isdigit():
            print(view.replace(day=int(chosen)).isoformat())
            return
        elif code == 0:
            return  # 点到空白/星期名，忽略并关闭
        else:
            # rofi 起不来、参数不兼容等都在这里；不静默吞掉，免得「点了没反应」无从排查
            print(f"calendar-view.py: rofi 返回未知状态 {code}", file=sys.stderr)
            raise SystemExit(1)


if __name__ == "__main__":
    main()
