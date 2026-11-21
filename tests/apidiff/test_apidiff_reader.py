"""The reader: one dump's files merged by key, a `decls.txt` read as a dump, and what two dumps
are compared on."""

from __future__ import annotations

import json
import re
from pathlib import Path

import pytest
from conftest import DATA, NAMES_FIELDS, SCRIPTS, decl, write_file

from apidiff.core import reader
from apidiff.core.feature import Feature
from apidiff.core.fields import is_str
from apidiff.core.reader import (
    API_FILE,
    DECLS_FILE,
    KEYS,
    SCHEMA,
    Dump,
    DumpError,
    comparable,
    read_api,
    read_dump,
    reduce_rows,
    shared_fields,
)

APIDUMP = SCRIPTS / "apidump"
OLD_DUMPER = SCRIPTS / "dumpReasonableDecls.lean"


def specs(*keys: str) -> dict:
    """A toy feature's fields, since names reads none yet."""
    f = Feature("toy")
    for k in keys:
        f.field(k, 1, None, is_str)
    return {fl.key: fl for fl in f.fields}


def test_reads_the_recorded_test_dump():
    d = read_dump(DATA / "order-bounds-basic")
    assert d.fields == NAMES_FIELDS
    assert len(d.decls) == 311 and len(d.modules) == 1
    assert d.dropped == [] and d.source == API_FILE


def test_a_lone_file_reads_as_a_dump(tmp_path):
    f = write_file(tmp_path / "api.jsonl", {"n": 1, "mod": 1}, [decl("a")])
    assert set(read_dump(f).decls) == {"a"}


def test_another_file_is_merged_by_key(tmp_path):
    write_file(tmp_path / "api.jsonl", {"n": 1, "mod": 1, "k": 1},
               [decl("a"), decl("b"), {"mod": "M"}])
    write_file(tmp_path / "api.extra.jsonl", {"n": 1, "mod": 1, "x": 1},
               [{"n": "b", "x": "a"}, {"mod": "M", "y": 1}])
    d = read_dump(tmp_path)
    assert d.fields == {"n": 1, "mod": 1, "k": 1, "x": 1}
    assert d.decls["b"]["x"] == "a" and "x" not in d.decls["a"]
    assert d.modules["M"]["y"] == 1


@pytest.mark.parametrize("fields, rows, why", [
    ({"n": 1, "mod": 1, "x": 1}, [{"n": "zzz", "x": "a"}], "a name that `api.jsonl` lacks"),
    ({"n": 1, "mod": 1, "k": 1}, [{"n": "a", "k": "def"}], "lists `k`, as another file"),
    ({"n": 2, "mod": 1}, [], "does not list `n` at version 1"),
])
def test_an_unusable_other_file_is_left_out(tmp_path, fields, rows, why):
    write_file(tmp_path / "api.jsonl", {"n": 1, "mod": 1, "k": 1}, [decl("a")])
    write_file(tmp_path / "api.extra.jsonl", fields, rows)
    d = read_dump(tmp_path)
    assert [f for f, _ in d.dropped] == ["api.extra.jsonl"]
    assert why in d.dropped[0][1]
    assert d.decls["a"] == decl("a")


def test_an_unparseable_other_file_is_left_out(tmp_path):
    write_file(tmp_path / "api.jsonl", {"n": 1, "mod": 1}, [decl("a")])
    (tmp_path / "api.extra.jsonl").write_bytes(b"\xff\n")
    assert read_dump(tmp_path).dropped == [("api.extra.jsonl", "line 1 is not UTF-8")]


@pytest.mark.parametrize("content, why", [
    ("", "it is empty"),
    ('{"schema": 2, "fields": {}}\n', "newer than"),
    ('{"schema": 1, "fields": {"n": 1, "mod": 1}}\n{"mod": "M"}\n', "no declarations"),
    ('{"schema": 1, "fields": {"n": 1, "mod": 1}}\n{"n": "a"}\n{"n": "a"}\n', "repeats"),
    ('{"schema": 1, "fields": {"n": 1, "mod": 1}}\n[1]\n', "not a JSON object"),
])
def test_an_unusable_api_jsonl_is_an_error(tmp_path, content, why):
    (tmp_path / "api.jsonl").write_text(content)
    with pytest.raises(DumpError, match=why):
        read_dump(tmp_path)


def test_an_api_jsonl_that_cannot_be_read_is_an_error(tmp_path):
    (tmp_path / "api.jsonl").mkdir()
    with pytest.raises(DumpError, match="could not be read"):
        read_dump(tmp_path)


# ------------------------------------------------------------------ `decls.txt`


def test_a_directory_from_before_the_api_dump_reads_its_decls_txt(tmp_path):
    (tmp_path / "decls.txt").write_text("b\na\n\na\n")
    (tmp_path / "imports.json").write_text("{}")
    d = read_dump(tmp_path)
    assert d.source == DECLS_FILE
    assert d.fields == {"n": 1}
    assert d.decls == {"a": {"n": "a"}, "b": {"n": "b"}} and list(d.decls) == ["a", "b"]
    assert d.modules == {} and d.dropped == []


def test_api_jsonl_wins_over_a_stray_decls_txt(tmp_path):
    write_file(tmp_path / "api.jsonl", NAMES_FIELDS, [decl("a")])
    (tmp_path / "decls.txt").write_text("a\nz\n")
    d = read_dump(tmp_path)
    assert d.source == API_FILE and set(d.decls) == {"a"}


def test_a_lone_file_not_named_jsonl_is_a_list_of_names(tmp_path):
    f = tmp_path / "ref.txt"
    f.write_text("a\nb")
    d = read_dump(f)
    assert d.source == DECLS_FILE and set(d.decls) == {"a", "b"}


def test_a_decls_txt_of_blank_lines_lists_no_declarations(tmp_path):
    """Read as it always was, though an `api.jsonl` with no declarations is an error."""
    f = tmp_path / "decls.txt"
    f.write_text("\n\n")
    assert read_dump(f).decls == {}


@pytest.mark.parametrize("make, why", [
    (lambda d: None, "has neither api.jsonl nor decls.txt"),
    (lambda d: (d / "decls.txt").write_text(""), "it is empty"),
    (lambda d: (d / "decls.txt").mkdir(), "it does not exist"),
])
def test_an_unusable_directory_is_an_error(tmp_path, make, why):
    make(tmp_path)
    with pytest.raises(DumpError, match=why):
        read_dump(tmp_path)


def test_a_missing_lone_file_is_an_error(tmp_path):
    with pytest.raises(DumpError, match="it does not exist"):
        read_dump(tmp_path / "decls.txt")
    with pytest.raises(DumpError, match="could not be read"):
        read_dump(tmp_path / "api.jsonl")


def test_a_decls_txt_that_is_not_utf8_is_an_error(tmp_path):
    f = tmp_path / "decls.txt"
    f.write_bytes(b"\xff\n")
    with pytest.raises(DumpError, match="could not be read"):
        read_dump(f)


# ------------------------------------------------------------------ comparing two dumps


def test_shared_fields_are_those_both_headers_list_at_one_version(tmp_path):
    a = read_dump(write_file(tmp_path / "a.jsonl", NAMES_FIELDS, [decl("x")]))
    b = read_dump(write_file(tmp_path / "b.jsonl", NAMES_FIELDS | {"k": 2, "t": 1},
                             [decl("x")]))
    assert shared_fields(a, b) == shared_fields(b, a) == ["m", "mod", "n"]


def test_a_decls_txt_shares_only_n(tmp_path):
    a = read_dump(write_file(tmp_path / "a.jsonl", NAMES_FIELDS, [decl("x")]))
    (tmp_path / "decls.txt").write_text("x\n")
    assert shared_fields(a, read_dump(tmp_path / "decls.txt")) == ["n"]


def test_fields_compared_are_those_a_feature_reads_at_the_version_both_have(tmp_path):
    a = read_dump(write_file(tmp_path / "a" / "api.jsonl", NAMES_FIELDS, [decl("x")]))
    b = read_dump(write_file(tmp_path / "b" / "api.jsonl", NAMES_FIELDS | {"k": 2, "zz": 1},
                             [decl("x")]))
    # `k` differs in version, `zz` no feature reads, and nothing reads `mod` but as a key.
    assert comparable(a, b, specs("k", "m")) == {"m"}
    # Fields no loaded feature reads are not compared, as names reads none yet.
    assert comparable(a, b, {}) == frozenset()


def test_rows_keep_only_their_key_and_compared_fields_without_empty_values(tmp_path):
    d = read_dump(write_file(tmp_path / "api.jsonl", NAMES_FIELDS | {"zz": 1},
                             [decl("x", zz=None), decl("y", m=None), {"mod": "M"}]))
    reduce_rows(d, specs("k", "m", "zz"), frozenset({"m", "zz"}))
    assert d.decls == {"x": {"n": "x", "m": "M"}, "y": {"n": "y"}}
    assert d.modules["M"] == {"mod": "M"}


def test_with_no_field_read_rows_keep_their_key_alone(tmp_path):
    d = read_dump(DATA / "order-bounds-basic")
    reduce_rows(d, {}, frozenset())
    assert all(row == {"n": n} for n, row in d.decls.items())
    assert all(row == {"mod": m} for m, row in d.modules.items())


def test_a_value_of_the_wrong_type_is_an_error(tmp_path):
    d = read_dump(write_file(tmp_path / "api.jsonl", NAMES_FIELDS, [decl("x", k=3)]))
    with pytest.raises(DumpError, match="`k` is not what that field holds"):
        reduce_rows(d, specs("k"), frozenset({"k"}))


# ------------------------------------------------------------------ moved from `apiDump.py`'s
# tests, `tests/decls_diff/test_api_dump.py`, with their assertions unchanged

# A schema-1 header. Keep it at schema 1 when `SCHEMA` goes up: `master` artifacts written
# at schema 1 are still compared for 90 days after the bump.
HEADER = {"schema": 1, "fields": {"n": 1, "k": 1, "m": 1, "mod": 1}}


def _write(p: Path, rows: list) -> Path:
    p.write_text("".join(json.dumps(r) + "\n" for r in rows))
    return p


# `api.jsonl` from `dumpReasonableDecls.lean --out-dir` on `Mathlib.Order.Bounds.Basic`, at
# mathlib4 `079459b1486` (v4.36.0-rc2), which `dump.sh` writes too. Re-record it when the
# dumper's fields change.
class TestRealDump:
    def test_parses(self) -> None:
        """The dumper's own output reads cleanly, declarations sorted by name: Lean's
        `String.lt` and Python's `<` both compare code points."""
        api = read_api(DATA / "order-bounds-basic" / "api.jsonl")
        assert len(api.decls) == 311
        assert list(api.decls) == sorted(api.decls)
        assert list(api.modules) == ["Mathlib.Order.Bounds.Basic"]
        assert api.decls["upperBounds_union"] == {
            "n": "upperBounds_union", "k": "thm", "m": "Mathlib.Order.Bounds.Basic"}


class TestReadApi:
    def test_rows_and_header(self, tmp_path: Path) -> None:
        api = read_api(_write(tmp_path / "a.jsonl", [
            HEADER,
            {"n": "foo", "k": "thm", "m": "M"},
            {"mod": "M"},
        ]))
        assert api.fields == HEADER["fields"]
        assert api.decls == {"foo": {"n": "foo", "k": "thm", "m": "M"}}
        assert api.modules == {"M": {"mod": "M"}}

    def test_blank_lines_and_crlf(self, tmp_path: Path) -> None:
        """Blank lines are skipped; a trailing `\\r` is JSON whitespace."""
        p = tmp_path / "a.jsonl"
        p.write_bytes(b'\n' + json.dumps(HEADER).encode() + b'\r\n\n{"n": "foo"}\r\n')
        assert set(read_api(p).decls) == {"foo"}

    def test_undeclared_and_prototype_keys_are_kept(self, tmp_path: Path) -> None:
        """A prototype fingerprint row reads as is; keys the header does not list are
        simply never compared."""
        row = {"n": "foo", "k": "thm", "t": "123", "v": None, "d": None, "a": ["simp"],
               "p": False, "x": None, "g": False, "m": "M", "s": None,
               "dep": {"to": "bar", "since": "2026-01-01", "text": None}}
        api = read_api(_write(tmp_path / "a.jsonl", [HEADER, row]))
        assert api.decls["foo"] == row

    def test_name_with_line_separator(self, tmp_path: Path) -> None:
        """Lines split on `\\n` only, so a name `str.splitlines` would cut stays whole."""
        api = read_api(_write(tmp_path / "a.jsonl", [HEADER, {"n": "a\u2028b"}]))
        assert set(api.decls) == {"a\u2028b"}

    def test_escaped_surrogate_pair(self, tmp_path: Path) -> None:
        """A pair of `\\u` escapes is one character, and can be written out again."""
        p = tmp_path / "a.jsonl"
        p.write_text(json.dumps(HEADER) + '\n{"n": "a\\ud83d\\ude00", "k": "\\u0001"}\n')
        assert set(read_api(p).decls) == {"a\U0001f600"}

    @pytest.mark.parametrize("rows, reason", [
        ([], "it is empty"),
        ([{"n": "foo"}], "not a header"),
        ([{"schema": "1", "fields": {}}], "not a header"),
        ([{"schema": True, "fields": {}}], "not a header"),
        ([{"schema": 2, "fields": {"n": 1, "mod": 1}}], "newer than"),
        ([{"schema": 0, "fields": {"n": 1, "mod": 1}}], "different from"),
        ([{"schema": 1, "fields": ["n", "mod"]}], "not an object"),
        ([{"schema": 1, "fields": {"n": "1", "mod": 1}}], "map from names to versions"),
        ([{"schema": 1, "fields": {"n": True, "mod": 1}}], "map from names to versions"),
        ([{"schema": 1, "fields": {"n": 1, "mod": 1, "a\n::b": 1}}],
         "map from names to versions"),
        ([{"schema": 1, "fields": {"n": 1}}], "does not list `mod` at version 1"),
        ([{"schema": 1, "fields": {"mod": 1}}], "does not list `n` at version 1"),
        # Names are compared whatever the field versions, so their key cannot move.
        ([{"schema": 1, "fields": {"n": 2, "mod": 1}}], "does not list `n` at version 1"),
        ([{"schema": 1, "fields": {"n": 1, "mod": 2}}], "does not list `mod` at version 1"),
        # As an empty `decls.txt` is rejected: it would report every name removed.
        ([HEADER], "it lists no declarations"),
        ([HEADER, {"mod": "M"}], "it lists no declarations"),
        ([HEADER, {"n": "\ud800"}], "line 2 escapes an unpaired surrogate"),
        ([HEADER, {"n": "foo", "k": "\udc00"}], "line 2 escapes an unpaired surrogate"),
        ([HEADER, ["n", "foo"]], "line 2 is not a JSON object"),
        ([HEADER, {"k": "thm"}], "line 2 has neither or both"),
        ([HEADER, {"n": "foo", "mod": "M"}], "line 2 has neither or both"),
        ([HEADER, {"n": 3}], "line 2: `n` is not a string"),
        ([HEADER, {"n": "foo"}, {"n": "foo"}], "line 3 repeats an earlier `n`"),
        ([HEADER, {"mod": "M"}, {"mod": "M"}], "line 3 repeats an earlier `mod`"),
    ])
    def test_rejects(self, tmp_path: Path, rows: list, reason: str) -> None:
        with pytest.raises(DumpError, match=re.escape(reason)):
            read_api(_write(tmp_path / "a.jsonl", rows))

    def test_rejects_invalid_json(self, tmp_path: Path) -> None:
        p = tmp_path / "a.jsonl"
        p.write_text(json.dumps(HEADER) + "\n{not json\n")
        with pytest.raises(DumpError, match="line 2 is not valid JSON"):
            read_api(p)

    def test_rejects_deep_nesting(self, tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
        """Some Pythons' `json.loads` raise `RecursionError`, not `ValueError`, on deep
        nesting; which input triggers it depends on the version, so simulate it."""
        def deep(line: str) -> object:
            if line.startswith("[["):
                raise RecursionError("maximum recursion depth exceeded")
            return json.JSONDecoder().decode(line)
        monkeypatch.setattr(reader.json, "loads", deep)
        p = tmp_path / "a.jsonl"
        p.write_text(json.dumps(HEADER) + "\n[[[]]]\n")
        with pytest.raises(DumpError, match="line 2 is not valid JSON"):
            read_api(p)

    def test_rejects_non_utf8(self, tmp_path: Path) -> None:
        p = tmp_path / "a.jsonl"
        p.write_bytes(json.dumps(HEADER).encode() + b'\n{"n": "\xff"}\n')
        with pytest.raises(DumpError, match="line 2 is not UTF-8"):
            read_api(p)

    def test_rejects_unreadable(self, tmp_path: Path) -> None:
        """A directory where the file should be is reported, not raised as `OSError`."""
        with pytest.raises(DumpError, match="could not be read"):
            read_api(tmp_path)

    def test_messages_do_not_quote_the_file(self, tmp_path: Path) -> None:
        """Errors go into workflow annotations, so they must not echo PR-controlled text."""
        evil = "\n::warning::forged"
        for rows in ([HEADER, {"n": evil}, {"n": evil}],
                     [{"schema": 1, "fields": {"n": 1, "mod": 1, evil: 1}}],
                     [HEADER, {"n": evil, "mod": evil}]):
            with pytest.raises(DumpError) as e:
                read_api(_write(tmp_path / "a.jsonl", rows))
            assert "forged" not in str(e.value)


class TestSharedFields:
    def _dump(self, **fields: int) -> Dump:
        return Dump(fields=fields, decls={}, modules={})

    def test_same_fields(self) -> None:
        assert shared_fields(self._dump(n=1, k=1, mod=1),
                                 self._dump(n=1, k=1, mod=1)) == ["k", "mod", "n"]

    def test_field_on_one_side_only_is_not_compared(self) -> None:
        """An older base dump without `t` leaves `t` uncompared, in either direction."""
        old, new = self._dump(n=1, mod=1), self._dump(n=1, mod=1, t=1)
        assert shared_fields(old, new) == ["mod", "n"]
        assert shared_fields(new, old) == ["mod", "n"]

    def test_field_at_another_version_is_not_compared(self) -> None:
        """A field whose meaning changed (a new hash, say) is skipped until both agree."""
        assert shared_fields(self._dump(n=1, mod=1, t=1),
                                 self._dump(n=1, mod=1, t=2)) == ["mod", "n"]


def _pairs(lean_list: str) -> dict[str, int]:
    """`("k", 1), ("m", 1)`, from a Lean list literal, as a dict."""
    return {k: int(v) for k, v in re.findall(r'\("(\w+)", (\d+)\)', lean_list)}


def test_both_dumpers_and_the_reader_agree():
    """The schema, the fields and the file names are written in Lean, by both dumpers until
    mathlib4 calls `dump.sh`, and read in Python. Catch them drifting apart. Which fields the
    analysis reads is checked in `test_apidiff_names.py`."""
    recorded = read_api(DATA / "order-bounds-basic" / "api.jsonl").fields
    old = OLD_DUMPER.read_text()
    schema = re.search(r"def apiSchema : Nat := (\d+)", old)
    assert schema and int(schema.group(1)) == SCHEMA
    fields = re.search(r"def apiFields : List \(String × Nat\) := \[(.*)\]", old)
    assert fields
    assert _pairs(fields.group(1)) == recorded, \
        "re-record tests/apidiff/data/order-bounds-basic with the current dumper"
    for name in ("imports.json", API_FILE):
        assert f'd / "{name}"' in old

    core = (APIDUMP / "ApiDump" / "Core.lean").read_text()
    schema = re.search(r"def apiSchema : Nat := (\d+)", core)
    assert schema and int(schema.group(1)) == SCHEMA
    keys = re.search(r"def keyFields : List \(String × Nat\) := \[(.*)\]", core)
    assert keys and _pairs(keys.group(1)) == KEYS
    main = (APIDUMP / "Main.lean").read_text()
    features = re.search(r"def features : List Feature := \[(.*)\]", main)
    assert features
    dumped = dict(KEYS)
    for name in re.findall(r"(\w+)\.feature", features.group(1)):
        lean = (APIDUMP / "ApiDump" / f"{name}.lean").read_text()
        fs = re.search(r"fields := \[(.*)\]", lean)
        assert fs, name
        dumped |= _pairs(fs.group(1))
    assert dumped == recorded
    assert f'dir / "{API_FILE}"' in main
    assert 'dir / "imports.json"' in (SCRIPTS / "apidumpMathlib.lean").read_text()
