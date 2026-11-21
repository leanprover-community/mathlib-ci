"""The names feature: what no other feature explains is removed or added. It reads no field
yet, so `k` and `m` are dumped and not compared."""

from __future__ import annotations

import json
from pathlib import Path

from conftest import DATA, NAMES_FIELDS, decl

from apidiff.core.engine import analyse
from apidiff.core.policy import load_profile
from apidiff.core.reader import Dump
from apidiff.features import load


def dump(*rows, mods=(), fields=NAMES_FIELDS):
    return Dump(dict(fields), {r["n"]: dict(r) for r in rows}, {m: {"mod": m} for m in mods})


def run(base, head):
    return analyse(base, head, load(["names"]))


def test_what_is_gone_is_removed_and_what_is_new_is_added():
    d = run(dump(decl("a"), decl("b"), decl("c")), dump(decl("a"), decl("c"), decl("d")))
    assert [(it.cls, it.name, it.by) for it in d.items] == [
        ("removed", "b", "names.leftovers"), ("added", "d", "names.leftovers")]
    assert d.classes == {"removed": "removed or renamed", "added": "new declarations"}
    assert d.counts == {"base": 3, "head": 3, "removed": 1, "added": 1}


def test_nothing_is_folded():
    """A sub-declaration is listed on its own, as `declsDiff.py` lists it."""
    d = run(dump(decl("keep")), dump(decl("keep"), decl("New", "ind"), decl("New.x")))
    assert [(it.name, it.under) for it in d.items] == [("New", None), ("New.x", None)]


def test_kinds_and_modules_are_not_compared():
    d = run(dump(decl("a", m="A"), decl("b", k="ind")), dump(decl("a", m="B"), decl("b")))
    assert d.fields == frozenset() and d.items == []


def test_modules_are_not_classified():
    d = run(dump(decl("a"), mods=["A", "B"]), dump(decl("a"), mods=["B", "C"]))
    assert d.items == [] and d.names == {"removed": [], "added": []}


def test_the_lean_and_python_sides_agree_on_the_fields():
    """Each process's header, in the recorded test dump, lists the fields the Python features
    read from that process's file, and those dumped ahead of their first reader."""
    ahead = {"core": {"k", "m"}}  # read from PR 1a on
    want: dict[str, set] = {p: set(fs) for p, fs in ahead.items()}
    for f in load(load_profile("mathlib").features):
        for fl in f.fields:
            want.setdefault(fl.process, set()).add(fl.key)
    for path, process in ((DATA / "order-bounds-basic" / "api.jsonl", "core"),):
        header = json.loads(Path(path).read_text().splitlines()[0])
        assert set(header["fields"]) - {"n", "mod"} == want.get(process, set()), process
