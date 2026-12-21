"""layer 的目录查找规则：用户优先、存在标记、合并去重。"""

from __future__ import annotations

from support.omakase import Sandbox

PRELUDE = "import layer\n"


def test_find_prefers_first_root_and_checks_marker(sh, box: Sandbox):
    repo = box.home / "repo"
    user = box.home / "user"
    for root in (repo, user):
        for name in ("both", "only-repo", "no-marker"):
            (root / name).mkdir(parents=True)
    (repo / "both" / "colors.toml").write_text("bg=1\n")
    (user / "both" / "colors.toml").write_text("bg=2\n")
    (repo / "only-repo" / "colors.toml").write_text("bg=3\n")
    (user / "no-marker").mkdir(exist_ok=True)

    code = f"""{PRELUDE}
layer_find both colors.toml "{user}" "{repo}"; printf '%s|' "$REPLY"
layer_find only-repo colors.toml "{user}" "{repo}"; printf '%s|' "$REPLY"
layer_find no-marker colors.toml "{user}" "{repo}" || printf 'miss|'
layer_find without-enough-args || printf 'bad|%s' "$REPLY"
layer_find ../x colors.toml "{user}" "{repo}" || printf 'traversal'
"""
    r = sh(code).assert_rc(0)
    assert r.out == f"{user / 'both'}|{repo / 'only-repo'}|miss|bad|traversal", r.out


def test_list_merges_roots_with_marker_and_sorts(sh, box: Sandbox):
    repo = box.home / "repo"
    user = box.home / "user"
    for root, names in ((repo, ["b", "a"]), (user, ["c", "a"])):
        for name in names:
            (root / name).mkdir(parents=True)
            (root / name / "marker").write_text("x\n")
    (repo / "skip").mkdir()

    r = sh(f'{PRELUDE}layer_list marker "{repo}" "{user}"').assert_rc(0)
    assert r.out_lines == ["a", "b", "c"], r.out
