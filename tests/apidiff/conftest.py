"""Put `scripts/pr_summary` on sys.path, so tests can import `apidiff`; and helpers to write
dumps."""

from __future__ import annotations

import json
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
SCRIPTS = REPO / "scripts" / "pr_summary"
DATA = Path(__file__).resolve().parent / "data"

sys.path.insert(0, str(SCRIPTS))

NAMES_FIELDS = {"n": 1, "mod": 1, "k": 1, "m": 1}


def write_file(path: Path, fields: dict, rows: list[dict]) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    lines = [json.dumps({"schema": 1, "fields": fields})] + [json.dumps(r) for r in rows]
    path.write_text("\n".join(lines) + "\n")
    return path


def decl(n: str, k: str = "thm", m: str = "M", **kw) -> dict:
    return {"n": n, "k": k, "m": m, **kw}
