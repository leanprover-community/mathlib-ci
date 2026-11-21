"""A feature: the unit of the analysis's code. It declares its fields and classes, and
registers steps in the engine's phases (`engine.py`, which lists them in order).

Every step names the fields it needs, and is skipped unless both dumps are compared on all of
them. It also names the facts it reads and writes: a fact is what one step leaves for a later
one, and the engine checks, when it loads the features, that each is written before it is
read. The order between features is the order of the phases, and of the slots in Explain;
within those, it is the profile's order of features, then the order of registration.
"""

from __future__ import annotations

from collections.abc import Callable
from dataclasses import dataclass, field

from .fields import Field

# Explain's slots, in order. Only claimers take names from the pool, and only here.
# * `aux`: removed names that Lean realises on demand (`foo.eq_1`), which no one writes.
# * `deprecations`: new deprecations, and deprecated names renamed or removed.
# * `pairing`: renames found by statement, and names whose meaning moved to another name.
# * `leftovers`: what no earlier slot explained, which is gone or new.
SLOTS = ("aux", "deprecations", "pairing", "leftovers")

# The phases with steps, in order (`engine.analyse`).
PHASES = ("prepare", "explain", "compare", "rollup", "annotate", "fold")


@dataclass(frozen=True)
class Cls:
    key: str
    title: str
    # Where it is listed: lower first. Today's order of classes (#101's `CLASSES`), times 10,
    # so that each feature places its own classes without naming the others'.
    rank: int


@dataclass(frozen=True)
class Step:
    feature: str
    name: str
    phase: str
    fn: Callable
    needs: tuple[str, ...] = ()
    reads: tuple[str, ...] = ()
    writes: tuple[str, ...] = ()
    slot: str | None = None             # explain
    links: frozenset[str] = frozenset()  # compare: the kinds of link it runs on
    fields: tuple[str, ...] = ()         # compare: the fields it compares
    modules: bool = False                # compare: on module links rather than declarations

    @property
    def qualname(self) -> str:
        return f"{self.feature}.{self.name}"


@dataclass
class Feature:
    name: str
    depends: tuple[str, ...] = ()
    fields: list[Field] = field(default_factory=list)
    classes: dict[str, Cls] = field(default_factory=dict)
    steps: list[Step] = field(default_factory=list)

    def field(self, key: str, version: int, empty, check, **kw) -> None:
        self.fields.append(Field(key, version, empty, check, self.name, **kw))

    def cls(self, key: str, title: str, rank: int) -> None:
        self.classes[key] = Cls(key, title, rank)

    def _step(self, phase: str, needs=(), reads=(), writes=(), **kw):
        def register(fn: Callable) -> Callable:
            self.steps.append(Step(self.name, fn.__name__, phase, fn, tuple(needs),
                                   tuple(reads), tuple(writes), **kw))
            return fn
        return register

    def prepare(self, **kw):
        """`fn(run)`, once the names are split into removed, added and kept: claims what goes
        with another change rather than being listed on its own."""
        return self._step("prepare", **kw)

    def claimer(self, slot: str, **kw):
        """`fn(run)`, in an Explain slot: claims names from the pool, and makes links and
        items."""
        assert slot in SLOTS, slot
        return self._step("explain", slot=slot, **kw)

    def comparer(self, *fields: str, links=("same",), modules=False, needs=None, **kw):
        """`fn(link, out)`, on each link of the kinds named. On a `same` link it runs only where
        the rows differ; there it adds items of its own classes (`out.emit`), and on another
        kind it adds findings to the link's item (`out.find`)."""
        return self._step("compare", needs=fields if needs is None else needs,
                          links=frozenset(links), fields=fields, modules=modules, **kw)

    def rollup(self, **kw):
        """`fn(run)`, once every link is compared: items made from other items."""
        return self._step("rollup", **kw)

    def annotate(self, **kw):
        """`fn(run)`: adds findings and data to items that exist."""
        return self._step("annotate", **kw)

    def folder(self, **kw):
        """`fn(run)`: regroups items under others."""
        return self._step("fold", **kw)
