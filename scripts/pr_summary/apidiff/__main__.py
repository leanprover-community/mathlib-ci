"""apidiff: compare two API dumps and say what changed.

    python3 -m apidiff compare BASE HEAD [--profile P]

`BASE` and `HEAD` are dump directories, as `dump.sh` writes them, or lone files: `*.jsonl` is
an API dump, and any other file a `decls.txt` from before the API dump (`core/reader.py`).
`compare` prints the delta as JSON.

Run from `scripts/pr_summary/`, or with it on `PYTHONPATH`.
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from .core.engine import FeatureError, analyse
from .core.policy import ProfileError, load_profile
from .core.reader import DumpError, read_dump
from .features import load


def _read(path: Path, side: str):
    try:
        return read_dump(path)
    except DumpError as e:
        raise DumpError(f"the {side} dump: {e}") from None


def main(argv: list[str] | None = None) -> int:
    p = argparse.ArgumentParser(prog="apidiff", description=__doc__.strip().splitlines()[0])
    sub = p.add_subparsers(dest="cmd", required=True)
    c = sub.add_parser("compare", help="print the delta between two dumps, as JSON")
    c.add_argument("base", type=Path)
    c.add_argument("head", type=Path)
    c.add_argument("--profile", default="mathlib")
    args = p.parse_args(argv)
    try:
        profile = load_profile(args.profile)
        base, head = _read(args.base, "base"), _read(args.head, "head")
        delta = analyse(base, head, load(profile.features))
    except (DumpError, ProfileError, FeatureError) as e:
        print(f"apidiff: {e}", file=sys.stderr)
        return 1
    json.dump(delta.to_json(), sys.stdout, indent=1, ensure_ascii=False)
    print()
    return 0


if __name__ == "__main__":
    sys.exit(main())
