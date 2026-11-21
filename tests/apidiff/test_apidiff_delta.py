"""The delta: the plain name diff beside the items, its JSON, `compare`, and the old
section's rows read from it."""

from __future__ import annotations

import json

import pytest
from conftest import NAMES_FIELDS, decl, write_file

from apidiff.__main__ import main
from apidiff.core.engine import analyse
from apidiff.core.feature import Feature
from apidiff.core.reader import Dump
from apidiff.features import load
from apidiff.render.namesdiff import rows
from apidiff.render.view import DeltaError, View


def dump(*rows, fields=NAMES_FIELDS):
    return Dump(dict(fields), {r["n"]: dict(r) for r in rows}, {})


def test_names_are_every_removed_and_added_declaration_sorted():
    d = analyse(dump(decl("b"), decl("a"), decl("z"), decl("keep")),
                dump(decl("keep"), decl("y"), decl("c")), load(["names"]))
    assert d.names == {"removed": ["a", "b", "z"], "added": ["c", "y"]}


def test_names_do_not_follow_what_explained_a_name():
    """A feature that claims a name, as later ones will (`aux`, renames, deprecations), takes
    it from the items, not from the name diff."""
    f = Feature("toy")
    f.cls("aux", "realised on demand", 230)

    @f.claimer("aux")
    def aux(run):
        run.item("aux", "f.eq_1")
        run.claim("removed", "f.eq_1")

    d = analyse(dump(decl("f"), decl("f.eq_1"), decl("g")), dump(decl("f")),
                [*load(["names"]), f])
    assert d.names == {"removed": ["f.eq_1", "g"], "added": []}
    assert [(it.cls, it.name) for it in d.items] == [("removed", "g"), ("aux", "f.eq_1")]


def test_to_json():
    f = Feature("toy")
    f.cls("tagged", "tagged", 300)

    @f.rollup()
    def tag(run):
        it = run.item("tagged", "y", data={"why": "x"}, refs=["a"])
        it.find("odd", level=2)

    d = analyse(dump(decl("a"), decl("x")), dump(decl("a"), decl("y")),
                [*load(["names"]), f])
    j = json.loads(json.dumps(d.to_json()))
    assert set(j) == {"schema", "fields", "counts", "names", "dropped", "classes", "links",
                      "items"}
    assert j["schema"] == 1 and j["fields"] == []
    assert j["names"] == {"removed": ["x"], "added": ["y"]}
    assert j["classes"] == {"removed": {"title": "removed or renamed"},
                            "added": {"title": "new declarations"},
                            "tagged": {"title": "tagged"}}
    # `same` links are left out: they are every name on both sides.
    assert j["links"] == [] and j["dropped"] == {}
    assert j["items"] == [
        {"cls": "removed", "name": "x", "by": "names.leftovers"},
        {"cls": "added", "name": "y", "by": "names.leftovers"},
        {"cls": "tagged", "name": "y", "data": {"why": "x"},
         "findings": [{"code": "odd", "level": 2}], "refs": ["a"], "by": "toy.tag"},
    ]


def test_a_file_left_out_is_in_the_delta(tmp_path, capsys):
    write_file(tmp_path / "a" / "api.jsonl", NAMES_FIELDS, [decl("x")])
    write_file(tmp_path / "b" / "api.jsonl", NAMES_FIELDS, [decl("x")])
    (tmp_path / "b" / "api.extra.jsonl").write_text("")
    assert main(["compare", str(tmp_path / "a"), str(tmp_path / "b")]) == 0
    j = json.loads(capsys.readouterr().out)
    assert j["dropped"] == {"head": [{"file": "api.extra.jsonl", "why": "it is empty"}]}


def test_compare_prints_the_delta(tmp_path, capsys):
    write_file(tmp_path / "base" / "api.jsonl", NAMES_FIELDS, [decl("a"), decl("b")])
    (tmp_path / "head").mkdir()
    (tmp_path / "head" / "decls.txt").write_text("a\nc\n")
    assert main(["compare", str(tmp_path / "base"), str(tmp_path / "head")]) == 0
    j = json.loads(capsys.readouterr().out)
    assert j["names"] == {"removed": ["b"], "added": ["c"]}
    assert j["counts"] == {"base": 2, "head": 2, "removed": 1, "added": 1}


def test_compare_says_which_side_cannot_be_read(tmp_path, capsys):
    write_file(tmp_path / "base" / "api.jsonl", NAMES_FIELDS, [decl("a")])
    (tmp_path / "head").mkdir()
    assert main(["compare", str(tmp_path / "base"), str(tmp_path / "head")]) == 1
    assert capsys.readouterr().err == (
        "apidiff: the head dump: it has neither api.jsonl nor decls.txt\n")


# ------------------------------------------------------------------ the old section


def test_the_old_section_renders_from_names_alone():
    """Its rows are the plain name diff, whatever claimed a name."""
    f = Feature("toy")
    f.cls("aux", "realised on demand", 230)

    @f.claimer("aux")
    def aux(run):
        run.item("aux", "f.eq_1")
        run.claim("removed", "f.eq_1")

    d = analyse(dump(decl("f"), decl("f.eq_1"), decl("g")), dump(decl("f"), decl("c")),
                [*load(["names"]), f])
    view = View(json.loads(json.dumps(d.to_json())))
    assert rows(view) == [("+", "c"), ("-", "f.eq_1"), ("-", "g")]


def test_a_delta_of_another_schema_is_refused():
    with pytest.raises(DeltaError, match="schema"):
        View({"schema": 2})
    with pytest.raises(DeltaError, match="misshapes"):
        View({"schema": 1, "fields": [], "counts": {}, "classes": {}, "items": []})
