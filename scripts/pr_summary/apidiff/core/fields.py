"""What a field of the dump is, to the reader: its key, its version, its empty value, and what
a value of it must look like. Each feature declares the fields its steps read
(`Feature.field`); the dumper's side of each is in `apidump/ApiDump/`, under the feature's
name. A field can be dumped before any feature reads it: the reader then leaves it out of the
rows, and it is not compared."""

from __future__ import annotations

from collections.abc import Callable
from dataclasses import dataclass


@dataclass(frozen=True)
class Field:
    key: str
    version: int
    # What a row that leaves the field out means: None, False or ().
    empty: object
    # Whether a value that is not the empty one is what the field holds.
    check: Callable[[object], bool]
    feature: str
    # The process whose file writes it: `core` for `api.jsonl`, or a project's name for
    # `api.PROJECT.jsonl`.
    process: str = "core"
    # On module rows rather than declaration rows.
    module: bool = False


def is_str(v) -> bool:
    return isinstance(v, str)


def is_empty(v) -> bool:
    """The empty values a dump may also write out: null, false and []."""
    return v is None or v is False or v == []
