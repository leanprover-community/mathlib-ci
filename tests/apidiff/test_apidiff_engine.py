"""The engine: features checked when loaded, steps run in phase and slot order, and steps
skipped without their fields. Names uses only the `leftovers` slot, so the rest is tried with
toy features."""

from __future__ import annotations

import pytest
from conftest import DATA, NAMES_FIELDS, decl

from apidiff.core.engine import FeatureError, analyse, check_features
from apidiff.core.feature import PHASES, SLOTS, Feature
from apidiff.core.fields import is_str
from apidiff.core.reader import Dump, read_dump
from apidiff.features import load


def dump(*rows, fields=NAMES_FIELDS, mods=()):
    return Dump(dict(fields), {r["n"]: dict(r) for r in rows}, {m: {"mod": m} for m in mods})


def toy(name: str = "toy", *keys: str, **kw) -> Feature:
    f = Feature(name, **kw)
    for k in keys:
        f.field(k, 1, None, is_str)
    return f


def test_the_test_dump_against_itself_is_no_change():
    d = analyse(read_dump(DATA / "order-bounds-basic"), read_dump(DATA / "order-bounds-basic"),
                load(["names"]))
    assert d.items == [] and d.classes == {}
    assert d.fields == frozenset()
    assert d.counts == {"base": 311, "head": 311, "removed": 0, "added": 0}
    assert d.names == {"removed": [], "added": []}


# ------------------------------------------------------------------ checked when loaded


def test_a_fact_read_before_it_is_written_is_refused():
    f = toy()

    @f.comparer("k", reads=("toy.late",))
    def early(link, out):
        pass

    @f.rollup(writes=("toy.late",))
    def late(run):
        pass

    with pytest.raises(FeatureError, match="reads"):
        check_features([f])


def test_a_fact_written_in_an_earlier_slot_may_be_read_in_a_later_one():
    a, b = toy("a"), toy("b")

    @b.claimer("aux", writes=("b.fact",))
    def writes(run):
        pass

    @a.claimer("leftovers", reads=("b.fact",))
    def reads(run):
        pass

    # `a` is loaded first, but its slot runs after `b`'s.
    check_features([a, b])


def test_two_features_declaring_one_field_are_refused():
    with pytest.raises(FeatureError, match="both declare k"):
        check_features([toy("a", "k"), toy("b", "k")])


def test_two_features_declaring_one_class_are_refused():
    a, b = toy("a"), toy("b")
    a.cls("c", "C", 0)
    b.cls("c", "C", 10)
    with pytest.raises(FeatureError, match="both declare the class c"):
        check_features([a, b])


def test_a_feature_needs_what_it_depends_on_loaded_first():
    with pytest.raises(FeatureError, match="needs names"):
        check_features([toy("late", depends=("names",)), *load(["names"])])
    check_features([*load(["names"]), toy("late", depends=("names",))])


# ------------------------------------------------------------------ the order of steps


def test_steps_run_in_phase_then_slot_order():
    seen = []
    f = toy("toy", "k")

    def record(what):
        def step(*args):
            seen.append(what)
        step.__name__ = what.replace(" ", "_")
        return step

    # Registered in the reverse of the order they run in.
    f.folder()(record("fold"))
    f.annotate()(record("annotate"))
    f.rollup()(record("rollup"))
    f.comparer("k")(record("compare"))
    for slot in reversed(SLOTS):
        f.claimer(slot)(record(f"explain {slot}"))
    f.prepare()(record("prepare"))

    analyse(dump(decl("a")), dump(decl("a", k="def")), [f])
    assert seen == ["prepare", *(f"explain {s}" for s in SLOTS), "compare", "rollup",
                    "annotate", "fold"]
    assert PHASES == ("prepare", "explain", "compare", "rollup", "annotate", "fold")


def test_within_a_phase_features_run_in_the_order_loaded():
    seen = []
    a, b = toy("a"), toy("b")
    a.rollup()(lambda run: seen.append("a"))
    b.rollup()(lambda run: seen.append("b"))
    analyse(dump(decl("x")), dump(decl("x")), [b, a])
    assert seen == ["b", "a"]


def test_a_step_is_skipped_unless_both_dumps_have_its_fields():
    seen = []
    f = toy("toy", "k", "q")
    f.prepare(needs=("q",))(lambda run: seen.append("q is not compared"))
    f.rollup(needs=("k",))(lambda run: seen.append("k is"))
    analyse(dump(decl("x")), dump(decl("x"), fields=NAMES_FIELDS | {"q": 1}), [f])
    assert seen == ["k is"]


def test_compare_runs_only_on_same_links_whose_rows_differ_on_fields_compared():
    seen = []
    f = toy("toy", "k")

    @f.comparer("k")
    def cmp(link, out):
        seen.append(link.base)

    base = dump(decl("a"), decl("b", k="def"), decl("c", m="A"), decl("gone"))
    head = dump(decl("a"), decl("b"), decl("c", m="B"), decl("new"))
    analyse(base, head, [f])
    # `c` differs only in `m`, which `toy` does not read.
    assert seen == ["b"]


def test_compare_on_module_links():
    seen = []
    f = toy("toy")
    f.field("mk", 1, None, is_str, module=True)

    @f.comparer("mk", modules=True)
    def cmp(link, out):
        seen.append(link.base)

    base = Dump(NAMES_FIELDS | {"mk": 1}, {"x": decl("x")},
                {"A": {"mod": "A", "mk": "1"}, "B": {"mod": "B", "mk": "1"}})
    head = Dump(NAMES_FIELDS | {"mk": 1}, {"x": decl("x")},
                {"A": {"mod": "A", "mk": "2"}, "B": {"mod": "B", "mk": "1"}})
    analyse(base, head, [f])
    assert seen == ["A"]


# ------------------------------------------------------------------ the pool, links and items


def test_a_claimer_takes_names_from_the_pool_and_links_them():
    f = toy("toy", "k")
    f.cls("renamed", "renamed", 50)

    @f.claimer("pairing")
    def pair(run):
        assert run.pool["removed"] == {"old"} and run.pool["added"] == {"new"}
        lk = run.link("renamed", "old", "new")
        lk.item = run.item("renamed", "new", refs=["old"])
        run.claim("removed", "old")
        run.claim("added", "new")

    @f.comparer("k", links=("renamed",))
    def kind(link, out):
        b, h = out.run.base[link.base], out.run.head[link.head]
        if b.get("k") != h.get("k"):
            out.find("kind-changed", was=b.get("k"))

    @f.claimer("leftovers")
    def left(run):
        assert run.pool["removed"] == set() and run.pool["added"] == set()

    d = analyse(dump(decl("old", k="def")), dump(decl("new")), [*load(["names"]), f])
    assert [(it.cls, it.name, it.by) for it in d.items] == [("renamed", "new", "toy.pair")]
    assert [(lk.kind, lk.base, lk.head, lk.by) for lk in d.links if lk.kind != "same"] == [
        ("renamed", "old", "new", "toy.pair")]
    assert [(f.code, f.data) for f in d.items[0].findings] == [("kind-changed", {"was": "def"})]
    # The plain name diff is the same whatever claimed the names.
    assert d.names == {"removed": ["old"], "added": ["new"]}


def test_a_fact_is_left_by_one_step_for_a_later_one():
    f = toy("toy")
    f.cls("c", "C", 0)

    @f.prepare(writes=("toy.seen",))
    def first(run):
        run.facts["toy.seen"] = sorted(run.pool["added"])

    @f.annotate(reads=("toy.seen",))
    def later(run):
        for n in run.facts["toy.seen"]:
            run.item("c", n)

    d = analyse(dump(decl("a")), dump(decl("a"), decl("b")), [f])
    assert [(it.name, it.by) for it in d.items] == [("b", "toy.later")]


def test_a_folder_puts_items_under_others():
    f = toy("toy")
    f.cls("c", "C", 0)

    @f.rollup()
    def make(run):
        run.item("c", "P")
        run.item("c", "P.x")

    @f.folder()
    def fold(run):
        for it in run.items:
            if it.name == "P.x":
                it.under, it.fold = "P", "sub"

    d = analyse(dump(decl("a")), dump(decl("a")), [f])
    assert [it.name for it in d.listed("c")] == ["P"]
    assert {rel: [c.name for c in its] for rel, its in d.under(d.items[0]).items()} == {
        "sub": ["P.x"]}


def test_items_are_ordered_by_class_rank_and_only_classes_with_items_are_listed():
    f = toy("toy")
    f.cls("late", "Late", 200)
    f.cls("early", "Early", 5)
    f.cls("unused", "Unused", 1)

    @f.rollup()
    def make(run):
        run.item("late", "z")
        run.item("early", "y")

    d = analyse(dump(decl("a")), dump(decl("a")), [f])
    assert [it.cls for it in d.items] == ["early", "late"]
    assert list(d.classes) == ["early", "late"]
