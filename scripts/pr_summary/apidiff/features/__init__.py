"""The features, each a module of this package with a `Feature` named `F`."""

from __future__ import annotations

import importlib

from ..core.feature import Feature


def load(names: list[str]) -> list[Feature]:
    """The named features, in the order given."""
    out = []
    for n in names:
        mod = importlib.import_module(f"{__name__}.{n}")
        out.append(mod.F)
    return out
