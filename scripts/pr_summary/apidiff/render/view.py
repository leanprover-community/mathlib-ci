"""The delta as rendering reads it: its JSON (`Delta.to_json`), and nothing else. Rendering
never sees the dumps, so what the delta does not carry, the output cannot show.

The delta's items come back as `core.delta.Item`s. An item's `children` are both the names it
carries and the names of the items folded under it, by relation.
"""

from __future__ import annotations

from ..core.delta import DELTA_SCHEMA, Finding, Item


class DeltaError(ValueError):
    """The delta cannot be rendered."""


def _item(d: dict) -> Item:
    fs = [Finding(f["code"], {k: v for k, v in f.items() if k != "code"})
          for f in d.get("findings", [])]
    return Item(d["cls"], d["name"], dict(d.get("data", {})), fs, list(d.get("refs", [])),
                {k: list(v) for k, v in d.get("children", {}).items()}, d.get("under"),
                d.get("fold"), d.get("by", ""), bool(d.get("module")))


class View:
    def __init__(self, d: dict):
        schema = d.get("schema")
        if type(schema) is not int or not 1 <= schema <= DELTA_SCHEMA:
            raise DeltaError(f"its schema is not one this renderer reads (1 to {DELTA_SCHEMA})")
        try:
            self.fields = frozenset(d["fields"])
            self.counts: dict = d["counts"]
            self.names: dict[str, list[str]] = {k: list(d["names"][k])
                                                for k in ("removed", "added")}
            self.classes: dict[str, str] = {k: c["title"] for k, c in d["classes"].items()}
            self.items = [_item(x) for x in d["items"]]
        except (KeyError, TypeError) as e:
            raise DeltaError(f"it lacks or misshapes {e}") from None
        self.dropped: dict = d.get("dropped", {})

    def listed(self, cls: str) -> list[Item]:
        """A class's items, less those folded under another."""
        return [it for it in self.items if it.cls == cls and it.under is None]
