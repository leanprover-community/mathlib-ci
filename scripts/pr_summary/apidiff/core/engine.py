"""The engine: two dumps in, a delta out, in phases.

1. **Prepare.** Split the names into removed, added and kept, for declarations and modules;
   link every kept name `same`. Removed and added names make the *pool*. Then the features'
   prepare steps.
2. **Explain.** Claimers run slot by slot (`feature.SLOTS`). A claimer that explains a name
   takes it from the pool, and makes links and items. What is left at the end is gone or new:
   the `leftovers` slot lists it.
3. **Compare.** Each comparer runs on the links of the kinds it names.
4. **Rollup.** Items made from other items, such as new modules from the moves into them.
5. **Annotate.** Findings and data added to items that exist.
6. **Fold.** Items regrouped under others.

Then the engine summarises: the counts, the plain name diff, and the classes with items, in
the order to list them.

The engine runs names in sorted order and features in the profile's order, so the same dumps
always give the same delta. Analysis writes no sentence.
"""

from __future__ import annotations

from collections.abc import Iterable

from .delta import Delta, Item, Link
from .feature import PHASES, SLOTS, Feature, Step
from .fields import Field
from .reader import Dump, comparable, reduce_rows


class FeatureError(ValueError):
    """The features do not fit together."""


def _ordered(features: list[Feature]) -> list[Step]:
    """Every step, in the order it runs."""
    steps = [s for f in features for s in f.steps]
    out = []
    for phase in PHASES:
        here = [s for s in steps if s.phase == phase]
        if phase == "explain":
            here = [s for slot in SLOTS for s in here if s.slot == slot]
        out += here
    return out


def check_features(features: list[Feature]) -> dict[str, Field]:
    """Check that the features fit together, and return their fields by key."""
    names = [f.name for f in features]
    specs: dict[str, Field] = {}
    classes: dict[str, str] = {}
    for f in features:
        for d in f.depends:
            if d not in names[: names.index(f.name)]:
                raise FeatureError(f"{f.name} needs {d} loaded before it")
        for fl in f.fields:
            if fl.key in specs:
                raise FeatureError(f"{f.name} and {specs[fl.key].feature} both declare {fl.key}")
            specs[fl.key] = fl
        for c in f.classes:
            if c in classes:
                raise FeatureError(f"{f.name} and {classes[c]} both declare the class {c}")
            classes[c] = f.name
    written: set[str] = set()
    for s in _ordered(features):
        missing = [r for r in s.reads if r not in written]
        if missing:
            raise FeatureError(f"{s.qualname} reads {missing} before any step writes it")
        written |= set(s.writes)
    return specs


class Out:
    """What a comparer adds to, for one link."""

    def __init__(self, run: Run, link: Link):
        self.run, self.link = run, link

    def emit(self, cls: str, data: dict | None = None, refs: Iterable[str] = (),
             **kw) -> Item:
        name = self.link.head
        return self.run.item(cls, name, data=data, refs=refs, module=self.link.module, **kw)

    def find(self, code: str, **data) -> None:
        assert self.link.item is not None, "a `same` link has no item to add findings to"
        self.link.item.find(code, **data)


class Run:
    """One analysis: what the steps read and add to."""

    def __init__(self, base: Dump, head: Dump, fields: frozenset[str], features: list[Feature]):
        self.base, self.head = base.decls, head.decls
        self.bmods, self.hmods = base.modules, head.modules
        self.fields = fields
        self.features = features
        bn, hn = set(self.base), set(self.head)
        bm, hm = set(self.bmods), set(self.hmods)
        # Every name gone or new, and the pool: those no step has explained yet.
        self.removed, self.added = frozenset(bn - hn), frozenset(hn - bn)
        self.mods_removed, self.mods_added = frozenset(bm - hm), frozenset(hm - bm)
        self.pool = {"removed": set(self.removed), "added": set(self.added),
                     "mod-removed": set(self.mods_removed), "mod-added": set(self.mods_added)}
        self.claimed: dict[tuple[str, str], str] = {}  # (pool, name) -> the step
        self.links: list[Link] = []
        self.items: list[Item] = []
        self.facts: dict[str, object] = {}
        self.step: Step | None = None

    def has(self, *fields: str) -> bool:
        """Were the two dumps compared on all of `fields`?"""
        return all(f in self.fields for f in fields)

    def claim(self, pool: str, name: str) -> None:
        self.pool[pool].discard(name)
        self.claimed[(pool, name)] = self.step.qualname if self.step else ""

    def item(self, cls: str, name: str, data: dict | None = None, refs: Iterable[str] = (),
             **kw) -> Item:
        it = Item(cls, name, dict(data or {}), refs=list(refs),
                  by=self.step.qualname if self.step else "", **kw)
        self.items.append(it)
        return it

    def link(self, kind: str, base: str, head: str, **kw) -> Link:
        lk = Link(kind, base, head, self.step.qualname if self.step else "prepare", **kw)
        self.links.append(lk)
        return lk

    def listed(self, cls: str) -> list[Item]:
        return [it for it in self.items if it.cls == cls and it.under is None]

    def _same(self, link: Link) -> bool:
        """Do the rows agree on the fields compared?"""
        b = (self.bmods if link.module else self.base)[link.base]
        h = (self.hmods if link.module else self.head)[link.head]
        return b == h


def analyse(base: Dump, head: Dump, features: list[Feature]) -> Delta:
    """Classify every difference between two dumps, on the fields both have at the version
    the features read. The dumps' rows are reduced to those fields in place."""
    specs = check_features(features)
    fields = comparable(base, head, specs)
    reduce_rows(base, specs, fields)
    reduce_rows(head, specs, fields)
    run = Run(base, head, fields, features)

    for n in sorted(set(run.base) & set(run.head)):
        run.link("same", n, n)
    for m in sorted(set(run.bmods) & set(run.hmods)):
        run.link("same", m, m, module=True)

    for s in _ordered(features):
        if not run.has(*s.needs):
            continue
        run.step = s
        if s.phase == "compare":
            for lk in list(run.links):
                if lk.kind not in s.links or lk.module != s.modules:
                    continue
                if lk.kind == "same" and run._same(lk):
                    continue
                s.fn(lk, Out(run, lk))
        else:
            s.fn(run)
        run.step = None

    ranks: dict[str, tuple[int, str]] = {}
    for f in features:
        for c in f.classes.values():
            ranks[c.key] = (c.rank, c.title)
    present = {it.cls for it in run.items if it.under is None}
    classes = {k: t for k, (_, t) in sorted(ranks.items(), key=lambda kv: kv[1][0])
               if k in present}
    order = {k: r for k, (r, _) in ranks.items()}
    items = sorted(run.items, key=lambda it: order.get(it.cls, 1_000_000))  # stable
    return Delta(
        fields=fields,
        counts={"base": len(run.base), "head": len(run.head),
                "removed": len(run.removed), "added": len(run.added)},
        names={"removed": sorted(run.removed), "added": sorted(run.added)},
        classes=classes, items=items, links=run.links,
        dropped={"base": base.dropped, "head": head.dropped},
    )
