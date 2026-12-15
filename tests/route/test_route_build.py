"""Exercise the route job with local GitHub responses and a real ZIP archive."""

import io
import json
import os
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest.mock import patch

from scripts.route import route_build as rb

RUNS = "actions/workflows/build.yml/runs?branch=master&event=push&head_sha="
GRAPH = {"expired": False, "archive_download_url": "download"}
DOT = b"""
  "Mathlib.A" -> "Mathlib.B";
  "Mathlib.B" -> "Mathlib.C";
  "Mathlib.B" -> "Mathlib.D";
"""


def diff(*paths, base="base"):
    return {"merge_base_commit": {"sha": base}, "files": [{"filename": p} for p in paths]}


@patch.dict(os.environ, REPO="owner/repo", HEAD_SHA="head")
class RouteTest(unittest.TestCase):
    def setUp(self):
        self.responses = {
            "compare/master...head": diff("Mathlib/B.lean", "docs/x.md"),
            RUNS + "base": {"workflow_runs": [{"id": 1}]},
            "actions/runs/1/artifacts?name=import-graph-dot": {"artifacts": [GRAPH]},
        }
        self.dot = DOT
        api = patch.object(rb, "api", self.api)
        api.start()
        self.addCleanup(api.stop)

    def api(self, path):
        if path == "download":
            buf = io.BytesIO()
            with zipfile.ZipFile(buf, "w") as z:
                z.writestr("import_graph.dot", self.dot)
            return buf.getvalue()
        # A repeated lookup should fail the test.
        return json.dumps(self.responses.pop(path.removeprefix("repos/owner/repo/")))

    def older_graph(self, conclusion=None):
        self.responses.update({
            "actions/runs/1/artifacts?name=import-graph-dot": {"artifacts": []},
            "actions/runs/1/jobs": {"jobs": [{"name": "ci / Build", "conclusion": conclusion}]},
            "commits?sha=base&per_page=51": [{"sha": "base"}, {"sha": "parent"}],
            RUNS + "parent": {"workflow_runs": [{"id": 2}]},
            "actions/runs/2/artifacts?name=import-graph-dot": {"artifacts": [GRAPH]},
        })

    def test_rename_and_overlapping_imports(self):
        change = diff("Mathlib/New.lean", "Mathlib/C.lean", "Mathlib.lean")
        change["files"][0]["previous_filename"] = "Mathlib/A.lean"
        self.responses["compare/master...head"] = change
        self.assertEqual(rb.predict()[:2], (False, 5))

    def test_threshold(self):
        self.dot = b"".join(f'"Mathlib.B" -> "Mathlib.M{i}";\n'.encode() for i in range(1999))
        self.assertEqual(rb.predict()[:2], (True, 2000))

    def test_no_modules(self):
        self.responses["compare/master...head"] = diff("docs/x.md")
        self.dot = None  # A download would fail.
        self.assertEqual(rb.predict()[:2], (False, 0))

    def test_large_without_graph(self):
        for change in [diff("lean-toolchain"), diff(*(f"docs/{i}" for i in range(300)))]:
            self.responses = {"compare/master...head": change}
            self.assertEqual(rb.predict()[:2], (True, None))

    def test_cached_base(self):
        self.older_graph("success")
        self.assertEqual(rb.predict()[:2], (False, 3))

    def test_build_in_progress(self):
        self.older_graph()
        self.responses["compare/parent...head"] = diff("Mathlib/A.lean", base="parent")
        self.assertEqual(rb.predict()[:2], (False, 4))

    def test_no_build_in_bors_batch(self):
        self.older_graph()
        self.responses[RUNS + "base"] = {"workflow_runs": []}
        self.responses["compare/parent...head"] = diff("lakefile.lean", base="parent")
        self.assertEqual(rb.predict()[:2], (True, None))

    def test_no_graph(self):
        self.older_graph()
        self.responses["actions/runs/2/artifacts?name=import-graph-dot"] = {
            "artifacts": [dict(GRAPH, expired=True)]
        }
        self.assertEqual(rb.predict()[:2], (False, None))

    def test_outputs(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "out"
            os.environ["GITHUB_OUTPUT"] = str(out)
            os.environ["GITHUB_STEP_SUMMARY"] = str(Path(tmp) / "summary")
            rb.main()
            self.assertEqual(out.read_text(), "large=false\nmodules=3\n")
            with patch.object(rb, "api", side_effect=TimeoutError), patch("traceback.print_exc"):
                rb.main()
            self.assertEqual(out.read_text().splitlines()[-2:], ["large=false", "modules="])
