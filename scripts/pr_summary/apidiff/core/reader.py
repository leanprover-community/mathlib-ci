"""Read a dump directory, as `dump.sh` writes it, and reduce two dumps to what they can be
compared on.

A dump is `api.jsonl`, which has a row for every declaration and module, and any number of
`api.PROJECT.jsonl`, which have rows only where they hold something (`apidump/ApiDump/Core.lean`,
*Files*). Each file has its own header. The reader merges the files' rows by key.

* `api.jsonl` must be there and usable, with at least one declaration; otherwise `DumpError`.
* Another file that is unusable is left out, with the reason, in `Dump.dropped`: its fields
  are then not compared, as if its process had not run. That is the case when it cannot be
  parsed, when it names a declaration or module `api.jsonl` lacks, or when it lists a field
  another file lists too.

A directory written before the API dump (mathlib-ci #98, 2026-11-11) holds `decls.txt`, one
declaration name per line, instead. It reads as a dump whose header lists `n` alone, with no
module rows, and `Dump.source` says which file a dump came from. `master`'s artifacts are kept
90 days, so this goes once the last of them has expired.

The dump comes from the PR's own build, so it is untrusted. Anything malformed raises
`DumpError`, and no message quotes the file: the messages go to the workflow log.
"""

from __future__ import annotations

import json
import re
from dataclasses import dataclass, field
from pathlib import Path
from typing import BinaryIO

from .fields import Field, is_empty

# The line format this reader understands: `apiSchema` in `ApiDump.Core`. When it goes up,
# the reader must go on reading every older schema too, since `master` artifacts written
# before the bump are compared for up to 90 days.
SCHEMA = 1

# The keys that identify a row, at the only versions they have. Names are compared whatever
# the other fields are at, so changing what these hold needs a new `SCHEMA`.
KEYS = {"n": 1, "mod": 1}

API_FILE = "api.jsonl"
OTHER_FILES = "api.*.jsonl"
DECLS_FILE = "decls.txt"

# Field names are short identifiers, so that a list of them can go into a log line as it is.
_FIELD_NAME = re.compile(r"[A-Za-z_][A-Za-z0-9_]{0,31}")


class DumpError(ValueError):
    """The dump cannot be used. The message never quotes the file."""


@dataclass
class DumpFile:
    fields: dict[str, int]
    decls: dict[str, dict]
    modules: dict[str, dict]


@dataclass
class Dump:
    """A dump's files merged. Rows are as parsed, so a field may be missing from a row."""

    fields: dict[str, int]
    decls: dict[str, dict]
    modules: dict[str, dict]
    # (file name, reason) for each file other than `api.jsonl` that was left out.
    dropped: list[tuple[str, str]] = field(default_factory=list)
    # The file the dump's names came from: `API_FILE`, or `DECLS_FILE` for one written before
    # the API dump.
    source: str = API_FILE


def _read_header(row: dict) -> dict[str, int]:
    schema = row.get("schema")
    if type(schema) is not int:
        raise DumpError("the first line is not a header with an integer `schema`")
    if schema != SCHEMA:
        newer = "newer than" if schema > SCHEMA else "different from"
        raise DumpError(f"its schema is {newer} the one this reader knows ({SCHEMA})")
    fields = row.get("fields")
    if not isinstance(fields, dict):
        raise DumpError("the header's `fields` is not an object")
    for name, version in fields.items():
        if not _FIELD_NAME.fullmatch(name) or type(version) is not int:
            raise DumpError("the header's `fields` is not a map from names to versions")
    for key, version in KEYS.items():
        if fields.get(key) != version:
            raise DumpError(f"the header does not list `{key}` at version {version}")
    return fields


def _parse(fh: BinaryIO) -> DumpFile:
    fields: dict[str, int] | None = None
    decls: dict[str, dict] = {}
    modules: dict[str, dict] = {}
    # A binary file splits on `\n` only: unlike `str.splitlines`, never inside a JSON string.
    # Streamed, since a full `Mathlib` dump is tens of megabytes.
    for lineno, raw in enumerate(fh, 1):
        try:
            line = raw.decode("utf-8")
        except UnicodeDecodeError:
            raise DumpError(f"line {lineno} is not UTF-8") from None
        if not line.strip():
            continue
        try:
            row = json.loads(line)
        except (ValueError, RecursionError):
            raise DumpError(f"line {lineno} is not valid JSON") from None
        # The line is UTF-8, so only a `\u` escape can give an unpaired surrogate, which
        # would make writing the string back out fail.
        if "\\u" in line:
            try:
                json.dumps(row, ensure_ascii=False).encode("utf-8")
            except UnicodeEncodeError:
                raise DumpError(f"line {lineno} escapes an unpaired surrogate") from None
        if not isinstance(row, dict):
            raise DumpError(f"line {lineno} is not a JSON object")
        if fields is None:
            fields = _read_header(row)
            continue
        if ("n" in row) == ("mod" in row):
            raise DumpError(f"line {lineno} has neither or both of `n` and `mod`")
        key, table = ("n", decls) if "n" in row else ("mod", modules)
        name = row[key]
        if not isinstance(name, str):
            raise DumpError(f"line {lineno}: `{key}` is not a string")
        if name in table:
            raise DumpError(f"line {lineno} repeats an earlier `{key}`")
        table[name] = row
    if fields is None:
        raise DumpError("it is empty")
    return DumpFile(fields, decls, modules)


def read_file(path: Path) -> DumpFile:
    """Parse one file of a dump, or raise `DumpError` saying why it cannot be used."""
    try:
        with path.open("rb") as fh:
            return _parse(fh)
    except OSError:
        raise DumpError("it could not be read") from None


def _merge(dump: Dump, other: DumpFile) -> str | None:
    """Merge `other`'s rows into `dump`, or say why it cannot be."""
    shared = (set(other.fields) - set(KEYS)) & set(dump.fields)
    if shared:
        return f"it lists {', '.join(f'`{f}`' for f in sorted(shared))}, as another file does"
    if any(n not in dump.decls for n in other.decls) or any(
            m not in dump.modules for m in other.modules):
        return "it has a row for a name that `api.jsonl` lacks"
    for table, rows in ((dump.decls, other.decls), (dump.modules, other.modules)):
        for name, row in rows.items():
            table[name].update(row)
    dump.fields.update(other.fields)
    return None


def read_api(path: Path) -> Dump:
    """Read a dump directory with `api.jsonl`, or a lone `api.jsonl`, and merge its files
    (see above)."""
    main = path / API_FILE if path.is_dir() else path
    f = read_file(main)
    # Like an empty `decls.txt`: read as it is, it would report every declaration removed.
    if not f.decls:
        raise DumpError("it lists no declarations")
    dump = Dump(dict(f.fields), f.decls, f.modules)
    if path.is_dir():
        for other in sorted(path.glob(OTHER_FILES)):
            if other.name == API_FILE:
                continue
            try:
                why = _merge(dump, read_file(other))
            except DumpError as e:
                why = str(e)
            if why:
                dump.dropped.append((other.name, why))
    return dump


def read_decls(path: Path) -> set[str]:
    """Read a `decls.txt` dump into a set of declaration names.

    Blank lines are dropped. Duplicates are collapsed by virtue of using a set.
    """
    return {line for line in path.read_text().splitlines() if line}


def read_names(path: Path) -> Dump:
    """Read a `decls.txt`, as written before the API dump, as a dump whose header lists `n`
    alone. A file of blank lines lists no declarations, and is read so, as it always was."""
    if not path.is_file():
        raise DumpError("it does not exist")
    if path.stat().st_size == 0:
        raise DumpError("it is empty")
    try:
        names = read_decls(path)
    except (OSError, UnicodeDecodeError):
        raise DumpError("it could not be read") from None
    return Dump({"n": KEYS["n"]}, {n: {"n": n} for n in sorted(names)}, {}, source=DECLS_FILE)


def read_dump(path: Path) -> Dump:
    """Read one side: a dump directory, from its `api.jsonl` or else its `decls.txt`, or a lone
    file. A lone file named `*.jsonl` is an API dump; any other is a list of names."""
    if path.is_dir():
        if (path / API_FILE).exists():
            return read_api(path)
        if (path / DECLS_FILE).exists():
            return read_names(path / DECLS_FILE)
        raise DumpError(f"it has neither {API_FILE} nor {DECLS_FILE}")
    if path.suffix == ".jsonl":
        return read_api(path)
    return read_names(path)


# ------------------------------------------------------------------ comparing two dumps


def shared_fields(a: Dump, b: Dump) -> list[str]:
    """The fields both headers list at the same version, sorted."""
    return sorted(f for f, v in a.fields.items() if b.fields.get(f) == v)


def comparable(base: Dump, head: Dump, specs: dict[str, Field]) -> frozenset[str]:
    """The fields to compare: those a loaded feature reads, at the version both headers list.
    The keys are never compared: names are matched by them."""
    return frozenset(k for k, f in specs.items()
                     if base.fields.get(k) == f.version == head.fields.get(k))


def reduce_rows(dump: Dump, specs: dict[str, Field], fields: frozenset[str]) -> None:
    """Leave in each row, in place, only its key and the compared fields, each with a value of
    the right type that is not its empty one. So `row.get(f)` is the value or None whether the
    dumper left it out, wrote it out as empty, or it is not compared. Raises `DumpError` for a
    value of the wrong type."""
    for rows in (dump.decls, dump.modules):
        for row in rows.values():
            for key in list(row):
                if key in KEYS:
                    continue
                v = row[key]
                if key not in fields or is_empty(v):
                    del row[key]
                elif not specs[key].check(v):
                    raise DumpError(f"a row's `{key}` is not what that field holds")
