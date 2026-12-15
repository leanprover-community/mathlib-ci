#!/usr/bin/env python3
"""Predict the size of a mathlib4 build for the route job in build_template.yml.

Count changed Mathlib modules and their transitive importers. If the merge
base has no graph, try recent ancestor builds. Include intervening changes
unless the merge base's Build job succeeded. On error, keep the usual runner.
"""

import io
import json
import os
import re
import subprocess
import traceback
import zipfile
from collections import defaultdict

LARGE_MODULES = 2000
COMPARE_FILE_LIMIT = 300
ANCESTORS = 50
MASTER_RUNS = "actions/workflows/build.yml/runs?branch=master&event=push"
REBUILD_ALL = {"lakefile.lean", "lake-manifest.json", "lean-toolchain"}


def api(path):
    return subprocess.check_output(["gh", "api", path], timeout=30)


def get(path):
    return json.loads(api(f"repos/{os.environ['REPO']}/{path}"))


def compare(base):
    """Return the merge base, changed modules, and any reason to skip counting."""
    # The first page lists all changed files (up to 300). We don't need the commit list.
    diff = get(f"compare/{base}...{os.environ['HEAD_SHA']}?per_page=1")
    files = diff.get("files", [])
    paths = {f["filename"] for f in files}
    paths.update(f["previous_filename"] for f in files if "previous_filename" in f)

    reason = None
    if len(files) >= COMPARE_FILE_LIMIT:
        # GitHub truncates the file list at 300.
        reason = f"{len(files)} or more changed files"
    elif changed := paths & REBUILD_ALL:
        reason = f"{min(changed)} changed, so every module rebuilds"

    modules = {
        p.removesuffix(".lean").replace("/", ".")
        for p in paths
        if p.startswith("Mathlib/") and p.endswith(".lean")
    }
    return diff["merge_base_commit"]["sha"], modules, reason


def graph_url(run):
    artifacts = get(f"actions/runs/{run}/artifacts?name=import-graph-dot")["artifacts"]
    return next((a["archive_download_url"] for a in artifacts if not a["expired"]), None)


def older_graph(base):
    # Only the last commit of a Bors batch gets a master build. List the runs
    # once, then match by SHA in ancestry order, not by the time the runs started.
    commits = get(f"commits?sha={base}&per_page={ANCESTORS + 1}")
    start = commits[-1]["commit"]["committer"]["date"][:10]
    end = commits[0]["commit"]["committer"]["date"][:10]
    runs = get(f"{MASTER_RUNS}&created={start}..{end}&per_page=100&exclude_pull_requests=true")
    by_sha = {run["head_sha"]: run["id"] for run in runs["workflow_runs"]}
    # Bound the number of artifact requests even before graph uploads roll out.
    candidates = [c["sha"] for c in commits[1:] if c["sha"] in by_sha]
    for sha in candidates[:2]:
        if url := graph_url(by_sha[sha]):
            return sha, url
    return None, None


def build_succeeded(run):
    return any(
        job["name"].endswith("/ Build") and job["conclusion"] == "success"
        for job in get(f"actions/runs/{run}/jobs")["jobs"]
    )


def cascade(url, modules):
    """Count each changed module and each importer once, including new modules."""
    if not modules:
        return 0
    with zipfile.ZipFile(io.BytesIO(api(url))) as archive:
        dot = archive.read("import_graph.dot").decode()
    importers = defaultdict(set)
    for dep, mod in re.findall(r'^\s*"([^"]+)"\s*->\s*"([^"]+)"', dot, re.MULTILINE):
        importers[dep].add(mod)

    seen = set(modules)
    pending = list(modules)
    while pending:
        new = importers[pending.pop()] - seen
        seen.update(new)
        pending.extend(new)
    return len(seen)


def predict():
    base, modules, reason = compare("master")
    if reason:
        return True, None, reason

    graph = base
    runs = get(f"{MASTER_RUNS}&head_sha={base}")["workflow_runs"]
    run = runs[0] if runs else None
    cached = run and run["conclusion"] == "success"
    if cached and not modules:
        return False, 0, "no Mathlib modules changed"
    url = graph_url(run["id"]) if run else None
    if not url:
        graph, url = older_graph(base)
        if not url:
            return False, None, f"no recent import graph for {base}"

        if not cached and (not run or not build_succeeded(run["id"])):
            base, modules, reason = compare(graph)
            if reason:
                return True, None, f"{reason} since {base}"

    count = cascade(url, modules)
    return count >= LARGE_MODULES, count, f"{count} Mathlib modules since {base} (graph of {graph})"


def append(env, text):
    if path := os.getenv(env):
        with open(path, "a", encoding="utf-8") as f:
            print(text, file=f)


def main():
    try:
        large, count, reason = predict()
    except Exception:
        traceback.print_exc()
        large, count, reason = False, None, "no prediction"
    verdict = str(large).lower()
    print(f"::notice title=Large build::{verdict} ({reason})")
    append("GITHUB_STEP_SUMMARY", f"Large build: {verdict} ({reason})")
    append("GITHUB_OUTPUT", f"large={verdict}\nmodules={'' if count is None else count}")


if __name__ == "__main__":
    main()
