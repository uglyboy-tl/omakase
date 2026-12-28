"""属性测试：给「输入任意、边界密集」的纯函数 / 纯 stdin 解析器声明不变量，让生成器找反例。

判定标准：只能断言守恒类性质（不崩、行数守恒、可见文本不变），不断言具体输出。
规模故意压小：这类 bug 都在边界（空串、单字符、未闭合转义），不在长度。
"""

from __future__ import annotations

import calendar
import importlib
import subprocess
import sys
import tempfile
from pathlib import Path
from xml.etree import ElementTree

import hypothesis
from hypothesis import strategies as st

from support.omakase import PY_DIRS, REPO_ROOT, UI_KEYS_PY, Sandbox, run_cli

for _python_dir in PY_DIRS:
    if str(_python_dir) not in sys.path:
        sys.path.insert(0, str(_python_dir))

ansi_to_pango = importlib.import_module("ansi_to_pango")
keys_tool = importlib.import_module("ui_keys")

_CALENDAR_DIR = REPO_ROOT / "plugins" / "calendar"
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
    ansi_to_pango.parse_ansi_stream(text)


@hypothesis.settings(max_examples=40, deadline=None)
@hypothesis.given(st.lists(st.tuples(sgr, plain), max_size=6))
def test_ansi_colors_keep_text_intact(parts: list[tuple[str, str]]):
    """只出现颜色序列时，可见字符必须逐字保留（其它 CSI 不在本属性范围内）。"""
    data = "".join(code + chunk for code, chunk in parts)
    cells = ansi_to_pango.parse_ansi_stream(data)[0]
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
        [sys.executable, str(UI_KEYS_PY), "--align"],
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
    cells = ansi_to_pango.parse_ansi_stream(text)[0]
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


# 坏配置里只放 `键=值` 形式：不引入命令替换 / 分号 / 退出关键字，范围是坏值与坏格式
_conf_key = st.text(alphabet="abcdefghij_", min_size=1, max_size=6)
_conf_value = st.text(
    alphabet=st.sampled_from("'\"\\# =\t-._"),
    max_size=12,
)
_conf_lines = st.lists(st.tuples(_conf_key, _conf_value), max_size=6)


@hypothesis.settings(max_examples=20, deadline=None)
@hypothesis.given(_conf_lines)
def test_arbitrary_bad_config_does_not_crash(lines: list[tuple[str, str]]):
    """local.conf 是 source 的 shell：任意坏值 / 引号不平衡都不能让配置读取崩掉。"""
    body = "".join(f"{key}={value}\n" for key, value in lines)
    with tempfile.TemporaryDirectory(prefix="omakase-prop-") as tmp:
        sandbox = Sandbox(Path(tmp) / "box")
        conf = sandbox.config / "omakase" / "local.conf"
        conf.parent.mkdir(parents=True, exist_ok=True)
        conf.write_text(body)
        done = run_cli(sandbox, ["config", "ui_font_size"])
    assert done.rc == 0, f"local.conf={body!r}\n{done.err}"
    assert "unbound variable" not in done.err, done.err
    assert "Traceback (most recent call last)" not in done.err, done.err
