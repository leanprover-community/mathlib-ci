"""Names: which declarations are gone and which are new.

Always on: every other feature builds on it. Its dump part is `apidump/ApiDump/Names.lean`,
which also writes `k` and `m`; this module reads neither yet, so neither is compared.

* **The `leftovers` slot.** What no feature explained is `removed` or `added`. Modules are not
  classified.
"""

from __future__ import annotations

from ..core.feature import Feature

F = Feature("names")

F.cls("removed", "removed or renamed", 0)
F.cls("added", "new declarations", 120)


@F.claimer("leftovers")
def leftovers(run) -> None:
    """What no feature explained."""
    for n in sorted(run.pool["removed"]):
        run.item("removed", n)
        run.claim("removed", n)
    for a in sorted(run.pool["added"]):
        run.item("added", a)
        run.claim("added", a)
