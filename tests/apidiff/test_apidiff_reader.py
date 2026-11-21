"""The reader: one dump's files merged by key, a `decls.txt` read as a dump, and what two dumps
are compared on."""

from __future__ import annotations

import pytest
from conftest import DATA, NAMES_FIELDS, decl, write_file

from apidiff.core.feature import Feature
from apidiff.core.fields import is_str
from apidiff.core.reader import (
    API_FILE,
    DECLS_FILE,
    DumpError,
    comparable,
    read_dump,
    reduce_rows,
    shared_fields,
)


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
