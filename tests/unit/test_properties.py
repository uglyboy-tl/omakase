"""属性测试：给「输入任意、边界密集」的纯函数 / 纯 stdin 解析器声明不变量，让生成器找反例。

判定标准：只能断言守恒类性质（不崩、行数守恒、可见文本不变），不断言具体输出。
规模故意压小：这类 bug 都在边界（空串、单字符、未闭合转义），不在长度。
"""

from __future__ import annotations

import calendar
import importlib
import subprocess
import sys
from xml.etree import ElementTree

import hypothesis
from hypothesis import strategies as st

from support.omakase import PY_LIB

if str(PY_LIB) not in sys.path:
    sys.path.insert(0, str(PY_LIB))

ansi_parse = importlib.import_module("ansi_parse")
ansi_to_pango = importlib.import_module("ansi_to_pango")
keys_tool = importlib.import_module("keys")

_CALENDAR_DIR = PY_LIB.parents[1] / "plugins" / "calendar"
if str(_CALENDAR_DIR) not in sys.path:
    sys.path.insert(0, str(_CALENDAR_DIR))
calendar_view = importlib.import_module("calendar_view")

# 不含 ESC / 换行的文本：换行是行分隔符，不属于「可见字符原样保留」的范围
plain = st.text(alphabet=st.characters(blacklist_characters="\x1b\n\r\x00"), max_size=20)
sgr = st.sampled_from(["\x1b[31m", "\x1b[0m", "\x1b[1;32m", "\x1b[38;5;200m"])


@hypothesis.settings(max_examples=40, deadline=None)
@hypothesis.given(st.text(max_size=40))
def test_ansi_parse_never_crashes(text: str):
    """任意字节序列都不许抛异常：这条路径被 fastfetch 等外部输出直接喂。"""
    ansi_parse.parse_ansi_stream(text, ansi_parse.DEFAULT_PALETTE)


@hypothesis.settings(max_examples=40, deadline=None)
@hypothesis.given(st.lists(st.tuples(sgr, plain), max_size=6))
def test_ansi_colors_keep_text_intact(parts: list[tuple[str, str]]):
    """只出现颜色序列时，可见字符必须逐字保留（光标移动/清行不在本属性范围内）。"""
    data = "".join(code + chunk for code, chunk in parts)
    cells = ansi_parse.parse_ansi_stream(data, ansi_parse.DEFAULT_PALETTE)[0]
    visible = "".join(c for c, _, _ in cells if c != "\x00")
    assert visible == "".join(chunk for _, chunk in parts)


# 表格对齐：一行一个「键<TAB>描述」，没有制表符/换行的任意短文本
# 排除孤立代理项（Cs）：它们编不成 UTF-8，真实 stdin 里也不会出现
cell = st.text(
    alphabet=st.characters(blacklist_categories=("Cs",), blacklist_characters="\t\n\r"),
    min_size=1,
    max_size=4,
)
rows = st.lists(st.tuples(cell, cell), min_size=1, max_size=4)


@hypothesis.settings(max_examples=25, deadline=None)
@hypothesis.given(rows)
def test_column_align_keeps_line_count(rows: list[tuple[str, str]]):
    """对齐只改空白：除了「整行空白」的行会被跳过，输入几行输出就几行。"""
    stdin = "".join(f"{key}\t{desc}\n" for key, desc in rows)
    # 用字节管道：文本模式会把 \r 规整成 \n，行数就对不上了
    done = subprocess.run(
        [sys.executable, str(PY_LIB / "keys.py"), "--align"],
        input=stdin.encode(),
        capture_output=True,
    )
    assert done.returncode == 0, done.stderr
    # 按换行符数行：Unicode 行分隔符（如 \x85）会让 splitlines 多切
    kept = sum(1 for key, desc in rows if (key + "\t" + desc).strip())
    assert done.stdout.count(b"\n") == kept


# 一次一行的文本：换行由解析器当行分隔符，不属于单行内容
single_line = st.text(alphabet=st.characters(blacklist_categories=("Cc", "Cs")), max_size=20)


@hypothesis.settings(max_examples=30, deadline=None)
@hypothesis.given(single_line)
def test_pango_markup_is_well_formed(text: str):
    """Pango 标记必须能当 XML 解析：`&` / `<` / `>` 没转义就会在这里炸。"""
    cells = ansi_parse.parse_ansi_stream(text, ansi_parse.DEFAULT_PALETTE)[0]
    markup = ansi_to_pango.render_line_pango(cells)
    root = ElementTree.fromstring(f"<root>{markup}</root>")
    # 可见文本不能变：空格↔不换行空格不区分，行尾空白按设计会被裁掉
    visible = "".join(root.itertext())

    def norm(value: str) -> str:
        return value.replace("\u00a0", " ").rstrip()

    assert norm(visible) == norm(text)


@hypothesis.settings(max_examples=30, deadline=None)
@hypothesis.given(st.lists(single_line, max_size=8))
def test_sxhkd_entry_count_matches_key_lines(lines: list[str]):
    """「非缩进、非注释、非空」的行各算一个键位条目，解析器不能多吐或少吐。"""
    expected = sum(
        1
        for line in lines
        if line.strip() and not line.strip().startswith("#") and line[:1] not in (" ", "\t")
    )
    entries = list(keys_tool.iter_entries(lines))
    assert len(entries) == expected
    assert all(key for key, _ in entries)


@hypothesis.settings(max_examples=30, deadline=None)
@hypothesis.given(
    st.integers(min_value=1970, max_value=2100), st.integers(min_value=1, max_value=12)
)
def test_calendar_grid_lists_each_day_once(year: int, month: int):
    """任意年月：1..N 每天恰好出现一次，且网格按 7 列整除。"""
    entries, rows, _ = calendar_view.month_grid(year, month)
    days_in_month = calendar.monthrange(year, month)[1]
    days = sorted(int(entry) for entry in entries if entry.isdigit())
    assert days == list(range(1, days_in_month + 1))
    assert len(entries) % 7 == 0 and rows == len(entries) // 7


@hypothesis.settings(max_examples=30, deadline=None)
@hypothesis.given(st.lists(st.tuples(sgr, plain), max_size=5))
def test_ansi_roundtrip_keeps_visible_text(parts: list[tuple[str, str]]):
    """ANSI 渲染器重写转义序列时，不能吞掉或重复可见字符（行尾空白按设计会裁掉）。"""
    ansi_to_ansi = importlib.import_module("ansi_to_ansi")
    data = "".join(code + chunk for code, chunk in parts)
    cells = ansi_parse.parse_ansi_stream(data, ansi_parse.DEFAULT_PALETTE)[0]
    rendered = ansi_to_ansi.render_line_ansi(list(cells))
    again = ansi_parse.parse_ansi_stream(rendered, ansi_parse.DEFAULT_PALETTE)[0]
    visible = "".join(c for c, _, _ in again if c != "\x00")
    expected = "".join(chunk for _, chunk in parts)
    assert visible.rstrip() == expected.rstrip()
