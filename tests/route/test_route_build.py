"""Test runner prediction with local GitHub responses and a real ZIP archive."""

import io
import json
import os
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest.mock import patch

from scripts.route import route_build as rb

RUNS = "actions/workflows/build.yml/runs?branch=master&event=push"
HISTORY = RUNS + "&created=2026-10-20..2026-10-21&per_page=100&exclude_pull_requests=true"
GRAPH = {"expired": False, "archive_download_url": "download"}
DOT = b"""
  "Mathlib.A" -> "Mathlib.B";
  "Mathlib.B" -> "Mathlib.C";
  "Mathlib.B" -> "Mathlib.D";
"""


def diff(*paths, base="base"):
    return {"merge_base_commit": {"sha": base}, "files": [{"filename": p} for p in paths]}


def commit(sha, day):
    return {"sha": sha, "commit": {"committer": {"date": f"2026-10-{day}T12:00:00Z"}}}


@patch.dict(os.environ, REPO="owner/repo", HEAD_SHA="head")
class PredictionTest(unittest.TestCase):
    def setUp(self):
        self.responses = {
            "compare/master...head?per_page=1": diff("Mathlib/B.lean", "docs/x.md"),
            RUNS + "&head_sha=base": {"workflow_runs": [{"id": 1, "conclusion": None}]},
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
            "commits?sha=base&per_page=51": [commit("base", 21), commit("parent", 20)],
            HISTORY: {"workflow_runs": [{"id": 2, "head_sha": "parent"}]},
            "actions/runs/2/artifacts?name=import-graph-dot": {"artifacts": [GRAPH]},
        })

    def test_rename_and_overlapping_imports(self):
        change = diff("Mathlib/New.lean", "Mathlib/C.lean", "Mathlib.lean")
        change["files"][0]["previous_filename"] = "Mathlib/A.lean"
        self.responses["compare/master...head?per_page=1"] = change
        self.assertEqual(rb.predict()[:2], ("pr", 5))

    def test_threshold(self):
        self.dot = b"".join(f'"Mathlib.B" -> "Mathlib.M{i}";\n'.encode() for i in range(1999))
        self.assertEqual(rb.predict()[:2], ("pr-large", 2000))

    def test_no_modules(self):
        self.responses["compare/master...head?per_page=1"] = diff("docs/x.md")
        self.responses[RUNS + "&head_sha=base"]["workflow_runs"][0]["conclusion"] = "success"
        del self.responses["actions/runs/1/artifacts?name=import-graph-dot"]
        self.assertEqual(rb.predict()[:2], ("pr", 0))

    def test_docs_change_with_uncached_base(self):
        self.older_graph()
        self.responses["compare/master...head?per_page=1"] = diff("docs/x.md")
        self.responses["compare/parent...head?per_page=1"] = diff("Mathlib/A.lean", base="parent")
        self.assertEqual(rb.predict()[:2], ("pr", 4))

    def test_large_without_graph(self):
        for change in [diff("lean-toolchain"), diff(*(f"docs/{i}" for i in range(300)))]:
            self.responses = {"compare/master...head?per_page=1": change}
            self.assertEqual(rb.predict()[:2], ("pr-large", None))

    def test_cached_base(self):
        self.older_graph("success")
        self.assertEqual(rb.predict()[:2], ("pr", 3))

    def test_build_in_progress(self):
        self.older_graph()
        self.responses["compare/parent...head?per_page=1"] = diff("Mathlib/A.lean", base="parent")
        self.assertEqual(rb.predict()[:2], ("pr", 4))

    def test_no_build_in_bors_batch(self):
        self.older_graph()
        self.responses[RUNS + "&head_sha=base"] = {"workflow_runs": []}
        self.responses["compare/parent...head?per_page=1"] = diff("lakefile.lean", base="parent")
        self.assertEqual(rb.predict()[:2], ("pr-large", None))

    def test_no_graph(self):
        self.older_graph()
        self.responses["actions/runs/2/artifacts?name=import-graph-dot"] = {
            "artifacts": [dict(GRAPH, expired=True)]
        }
        self.assertEqual(rb.predict()[:2], ("pr", None))

    def test_bounded_lookup(self):
        self.older_graph()
        commits = [commit(str(i), 20) for i in range(2, 52)]
        self.responses["commits?sha=base&per_page=51"] = [commit("base", 21), *commits]
        # The latest run is not an ancestor. The rest arrive out of order.
        self.responses[HISTORY]["workflow_runs"] = [
            {"id": i, "head_sha": str(i)} for i in range(52, 1, -1)
        ]
        for i in (2, 3):
            self.responses[f"actions/runs/{i}/artifacts?name=import-graph-dot"] = {"artifacts": []}
        self.assertEqual(rb.predict()[:2], ("pr", None))

    def test_outputs(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "out"
            summary = Path(tmp) / "summary"
            os.environ["GITHUB_OUTPUT"] = str(out)
            os.environ["GITHUB_STEP_SUMMARY"] = str(summary)
            rb.main()
            self.responses["compare/master...head?per_page=1"] = diff("lean-toolchain")
            rb.main()
            with patch.object(rb, "api", side_effect=TimeoutError), patch("traceback.print_exc"):
                rb.main()
            self.assertEqual(out.read_text().splitlines(), [
                "runner=pr", "modules=3",
                "runner=pr-large", "modules=",
                "runner=pr", "modules=",
            ])
            self.assertIn("pr-large", summary.read_text())
            self.assertIn("no prediction", summary.read_text())
