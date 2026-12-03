"""`read-paths.py`: the read access of `lean` for a checkout."""

from __future__ import annotations

import json
import subprocess
import sys
from pathlib import Path

import pytest


def _run(script: Path, tmp_path: Path, inputs: object | None, *roots: str):
    shim = tmp_path / "shim"
    shim.mkdir()
    (shim / "real-sysroot").symlink_to("/usr")
    pkg = tmp_path / "pkg"
    pkg.mkdir()
    if inputs is not None:
        content = inputs if isinstance(inputs, str) else json.dumps(inputs)
        (pkg / "external-inputs.json").write_text(content)
    result = subprocess.run(
        [sys.executable, "-I", str(script), str(shim), str(pkg), *roots],
        capture_output=True, text=True,
    )
    return result, shim.resolve(), pkg.resolve()


def test_lists_the_roots_and_the_declared_inputs(read_paths_script: Path, tmp_path: Path) -> None:
    inputs = {"embedded": ["widget/src/a.sty"], "read": ["docs/references.bib"]}
    result, shim, pkg = _run(read_paths_script, tmp_path, inputs, "Mathlib", "Archive")
    assert result.returncode == 0, result.stderr
    assert result.stdout.strip().split(":") == [
        "/usr", "/etc/timezone", "/usr", str(shim), f"{pkg}/.lake",
        f"{pkg}/Mathlib.lean", f"{pkg}/Mathlib", f"{pkg}/Archive.lean", f"{pkg}/Archive",
        f"{pkg}/widget/src/a.sty", f"{pkg}/docs/references.bib",
    ]


@pytest.mark.parametrize("inputs", [None, {"embedded": ["widget/src/a.sty"]}])
def test_a_checkout_that_declares_no_reads_is_readable_as_a_whole(
    read_paths_script: Path, tmp_path: Path, inputs: object | None
) -> None:
    result, shim, pkg = _run(read_paths_script, tmp_path, inputs, "Mathlib")
    assert result.returncode == 0, result.stderr
    assert result.stdout.strip().split(":") == ["/usr", "/etc/timezone", "/usr", str(shim), str(pkg)]


@pytest.mark.parametrize("inputs", [
    {"embedded": ["../outside"], "read": []},
    {"embedded": [], "read": ["/etc/passwd"]},
    {"embedded": [], "read": ["a/../../b"]},
    {"embedded": [""], "read": []},
    {"read": []},
    {"embedded": "widget", "read": []},
    {"embedded": [1], "read": []},
    {"embedded": [], "read": "docs"},
    ["widget"],
    "not json",
])
def test_rejects_a_malformed_list(read_paths_script: Path, tmp_path: Path, inputs: object) -> None:
    result, _, _ = _run(read_paths_script, tmp_path, inputs, "Mathlib")
    assert result.returncode != 0
    assert result.stdout == ""
