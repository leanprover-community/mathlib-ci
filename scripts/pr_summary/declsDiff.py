#!/usr/bin/env python3
"""declsDiff.py — compute a `+NAME` / `-NAME` diff between two pre-computed
dumps produced by `dump.sh` (or `dumpReasonableDecls.lean`) and render a Markdown body for
the `#### Declarations diff` section of mathlib4's PR summary comment.

Each dump can be either a directory (`--ref-dir`, `--new-dir`) or a bare
`decls.txt` (`--ref-decls`, `--new-decls`). The sides are read by `apidiff`'s
reader and compared by its engine; the section is rendered from the delta's
name diff (`apidiff/render/namesdiff.py`). Only names are compared so far. When
both sides have an API dump, `--api-status` reports which fields they share,
but the rendered section is the same either way. An API dump that cannot be
read, or that lists no declarations, is an error, as a missing or empty
`decls.txt` is.
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

from apidiff.core.engine import analyse
from apidiff.core.policy import load_profile
from apidiff.core.reader import (
    API_FILE,
    DECLS_FILE,
    Dump,
    DumpError,
    read_dump,
    read_names,
    shared_fields,
)
from apidiff.features import load
from apidiff.render.namesdiff import render_override, rows
from apidiff.render.view import View

# Hint shown when one of the input dumps is missing or empty — the most
# common cause is that the master-side artifact for the merge-base wasn't
# found in CI's artifact store.
MERGE_HINT = (
    "This usually means the master-side artifact for the merge-base wasn't "
    "found in CI; try merging master into your PR and pushing to refresh."
)


def load_side(flag: str, dump_dir: Path | None, decls: Path | None) -> Dump | str:
    """Read one side, or return an error message. In a dump directory the names
    come from `api.jsonl`, or from `decls.txt` if the directory predates the API
    dump; otherwise from the bare `decls.txt`."""
    if dump_dir is not None:
        api_path = dump_dir / API_FILE
        if api_path.exists():
            try:
                return read_dump(dump_dir)
            except DumpError as e:
                return f"declsDiff.py: {flag} '{api_path}' is unusable: {e}."
        decls = dump_dir / DECLS_FILE
        if not decls.exists():
            return (f"declsDiff.py: {flag} '{dump_dir}' has neither {API_FILE} "
                    f"nor {DECLS_FILE}. {MERGE_HINT}")
    assert decls is not None  # parse_args requires one of the two
    err = validate_input(decls, flag)
    if err is not None:
        return err
    try:
        return read_names(decls)
    except DumpError as e:
        return f"declsDiff.py: {flag} '{decls}' is unusable: {e}."


def api_status(ref: Dump, new: Dump) -> tuple[str, str]:
    """Returns `used` and the fields at the same version in both API dumps, or
    `absent` and which side is missing the API dump. The only text the message
    takes from the dumps is field names, and the reader accepts only short
    identifiers as field names (`_FIELD_NAME` in `apidiff/core/reader.py`), so
    the message is safe to include in the step summary."""
    ref_api, new_api = ref.source == API_FILE, new.source == API_FILE
    if ref_api and new_api:
        fields = ", ".join(shared_fields(ref, new)) or "none"
        return "used", f"{API_FILE} on both sides; fields in common: {fields}"
    if not ref_api and not new_api:
        return "absent", f"names only: neither side has {API_FILE}"
    side = "reference" if not ref_api else "new"
    return "absent", f"names only: the {side} side has no {API_FILE}"


def validate_input(path: Path, flag: str) -> str | None:
    """Return an error string if `path` is missing/empty, or `None` if OK."""
    if not path.is_file():
        return f"declsDiff.py: {flag} '{path}' does not exist. {MERGE_HINT}"
    if path.stat().st_size == 0:
        return f"declsDiff.py: {flag} '{path}' is empty. {MERGE_HINT}"
    return None


def parse_args(argv: list[str] | None) -> argparse.Namespace:
    p = argparse.ArgumentParser(
        prog="declsDiff.py",
        description=__doc__.strip().splitlines()[0],
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    p.add_argument("--ref-dir", type=Path,
                   help=f"dump directory of the reference commit: its {API_FILE}, "
                        f"or {DECLS_FILE} if it predates the API dump")
    p.add_argument("--new-dir", type=Path,
                   help="dump directory of the new commit")
    p.add_argument("--ref-decls", type=Path,
                   help=f"{DECLS_FILE} of the reference commit, instead of --ref-dir")
    p.add_argument("--new-decls", type=Path,
                   help=f"{DECLS_FILE} of the new commit, instead of --new-dir")
    p.add_argument("--new-sha", default="",
                   help="full SHA of the new commit (for the stamp)")
    p.add_argument("--decls-override", type=Path,
                   help="write the Markdown override snippet here")
    p.add_argument("--diff-out", type=Path,
                   help="write the raw `+NAME` / `-NAME` lines here")
    p.add_argument("--counts-file", type=Path,
                   help="write the `<plus> <minus>` counts here")
    p.add_argument("--with-heading", action="store_true",
                   help="emit the `#### Declarations diff` heading and "
                        "`<details>` wrap in the override snippet")
    p.add_argument("--api-status", type=Path,
                   help="write `<state> <message>` about the API dumps here; "
                        "state is `used` (both sides have one) or `absent`")
    args = p.parse_args(argv)
    for side in ("ref", "new"):
        if (getattr(args, f"{side}_dir") is None) == (getattr(args, f"{side}_decls") is None):
            p.error(f"give exactly one of --{side}-dir and --{side}-decls")
    return args


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)

    sides: list[Dump] = []
    for name, dump_dir, decls in [("ref", args.ref_dir, args.ref_decls),
                                  ("new", args.new_dir, args.new_decls)]:
        flag = f"--{name}-dir" if dump_dir is not None else f"--{name}-decls"
        side = load_side(flag, dump_dir, decls)
        if isinstance(side, str):
            print(side, file=sys.stderr)
            return 1
        sides.append(side)
    ref, new = sides
    # Before the analysis, which reduces the rows in place; the headers are left as they are.
    state, message = api_status(ref, new)

    # Names need no version check: the reader accepts only dumps whose `n` is at the
    # version `decls.txt` names are (`KEYS` in `apidiff/core/reader.py`). The section is
    # rendered from the delta alone, as the comment will be.
    view = View(analyse(ref, new, load(load_profile("mathlib").features)).to_json())
    diff = rows(view)

    # The API dumps supply the names; their other fields do not change the output yet.
    print(f"declsDiff.py: API dump: {state}: {message}", file=sys.stderr)

    plus = sum(1 for sign, _ in diff if sign == "+")
    minus = sum(1 for sign, _ in diff if sign == "-")

    if args.decls_override is not None:
        args.decls_override.write_text(
            render_override(plus, minus, diff, args.new_sha or None,
                            with_heading=args.with_heading))
    if args.diff_out is not None:
        args.diff_out.write_text(
            "".join(f"{sign}{name}\n" for sign, name in diff))
    if args.counts_file is not None:
        args.counts_file.write_text(f"{plus} {minus}\n")
    if args.api_status is not None:
        args.api_status.write_text(f"{state} {message}\n")

    return 0


if __name__ == "__main__":
    sys.exit(main())
