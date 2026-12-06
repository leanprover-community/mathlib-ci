#!/usr/bin/env python3
"""Probe 3 (PLAN.md, step 8): the tool on a project downstream of Mathlib, as the project's PR's CI
would run it, with the base built in a worktree of the head's clone.

    downstream.py run HEAD BASE --profile FILE --work DIR [--tool DIR] [--target T …]
    downstream.py small [--work DIR]

**`run`**: HEAD is a clone at the head, built, with BASE in its history. DIR must not exist. Each
step is timed; the results go to DIR/summary.json and are printed.

1. **The base**: a worktree of HEAD at BASE, in DIR/base. Its `.lake/packages` is a link to the
   head's, since the tool stops unless the two manifests agree, and its `.lake/build` starts as a
   copy of the head's. Then `lake build -v TARGET…` there (the default targets if none) rebuilds
   only the modules whose inputs differ; what Lake did is counted. A module that only the head
   has keeps its `.olean` in the copy, so the base's index lists it: the tool finds it on one side
   only after the imports, and reads both sides again (`Main.lean`, `late`).
2. **The tool**: the apidiff package TOOL (`.worktrees/api-tool`'s by default), built from HEAD,
   so at its toolchain. Built in place: at another toolchain than TOOL's last build, pass a copy.
3. **`apidiff run --base-dir DIR/base`** in HEAD, with the diff's paths from `git diff`, and its
   peak RSS from `wait4`. Then again with `--all-modules`, every declaration compared, whose delta
   must be the same bytes.
4. **The render**: `apidiff-render` as Markdown, to DIR/delta.md.

**`small`**: probe 1's downstream case (`leanSidesCheck.py small`), with `dep` a git dependency,
whose revision both manifests give, rather than a path. `run` on it, then `apidiff run --base-dir`
on a clone of the base built from source: the two selections and deltas must be the same.

Exits 1 if a step fails or anything differs.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
# The tool's worktree, as `leanSidesCheck.py` finds it. `run` needs nothing else from this
# repository, so that it runs from a copy of this file alone, as on hosted runners.
TOOL = HERE.parents[2] / ".worktrees" / "api-tool" / "scripts" / "pr_summary" / "apidiff"

failures: list[str] = []


def fail(msg: str) -> None:
    print(f"FAIL: {msg}")
    failures.append(msg)


def sh(cmd: list, cwd: Path, env: dict | None = None) -> str:
    r = subprocess.run([str(c) for c in cmd], cwd=cwd, env=env, capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit(f"{' '.join(map(str, cmd))} in {cwd} exited {r.returncode}:\n{r.stdout}\n{r.stderr}")
    return r.stdout + r.stderr


def git(cwd: Path, *args: str) -> str:
    return sh(["git", "-c", "user.name=probe", "-c", "user.email=probe@example.invalid",
               "-c", "commit.gpgsign=false", *args], cwd).strip()


def measured(cmd: list, cwd: Path, log: Path, env: dict | None = None) -> tuple[int, float, float]:
    """CMD in CWD, its output to LOG: its exit code, wall time in s and peak RSS in GB, from
    `wait4`, so of CMD itself and the children it waited for."""
    t0 = time.monotonic()
    with open(log, "w") as f:
        p = subprocess.Popen([str(c) for c in cmd], cwd=cwd, env=env, stdout=f,
                             stderr=subprocess.STDOUT)
        _, status, ru = os.wait4(p.pid, 0)
    p.returncode = os.waitstatus_to_exitcode(status)
    rss = ru.ru_maxrss * (1 if sys.platform == "darwin" else 1024) / 1e9
    return p.returncode, round(time.monotonic() - t0, 2), round(rss, 2)


def lake_env(head: Path) -> dict:
    """The environment `lake env` gives in HEAD, so that the tool runs without `lake` around it."""
    env = dict(os.environ)
    for k in ("LEAN_PATH", "LEAN_SYSROOT"):
        env[k] = sh(["lake", "env", "printenv", k], head).strip()
    return env


def du_mb(path: Path) -> int:
    return int(sh(["du", "-sk", path], path.parent).split()[0]) // 1024


def actions(out: str) -> dict[str, list[str]]:
    """What `lake build -v` says it did, by action word (`Built`, `Replayed`, …), with the
    targets, as `lakeCache.py` reads it."""
    acts: dict[str, list[str]] = {}
    for line in out.splitlines():
        parts = line.split()
        for i, p in enumerate(parts[:-2]):
            if p.startswith("[") and p.endswith("]") and "/" in p and parts[i + 1][0].isupper():
                acts.setdefault(parts[i + 1], []).append(parts[i + 2])
                break
    return acts


def run(head: Path, base: str, profile: Path, work: Path, tool: Path,
        targets: list[str]) -> dict:
    head, profile, work, tool = head.resolve(), profile.resolve(), work.resolve(), tool.resolve()
    if work.exists():
        sys.exit(f"{work} exists")
    work.mkdir(parents=True)
    s: dict = {"head": git(head, "rev-parse", "HEAD"), "base": git(head, "rev-parse", base)}
    print(f"== head {s['head'][:12]}, base {s['base'][:12]}, "
          f"{(head / 'lean-toolchain').read_text().strip()}")

    # 1. The base: a worktree sharing the head's packages, from a copy of its build.
    bw = work / "base"
    t0 = time.monotonic()
    git(head, "worktree", "add", "-q", "--detach", str(bw), s["base"])
    s["worktree_s"] = round(time.monotonic() - t0, 2)
    (bw / ".lake").mkdir()
    (bw / ".lake" / "packages").symlink_to(head / ".lake" / "packages")
    t0 = time.monotonic()
    shutil.copytree(head / ".lake" / "build", bw / ".lake" / "build", symlinks=True)
    s["copy_s"] = round(time.monotonic() - t0, 2)
    s["build_dir_mb"] = du_mb(bw / ".lake" / "build")
    code, s["base_build_s"], _ = measured(["lake", "build", "-v", *targets], bw,
                                          work / "base-build.log")
    if code != 0:
        sys.exit(f"the base's build exited {code}: {work / 'base-build.log'}")
    acts = actions((work / "base-build.log").read_text())
    s["base_build"] = {a: len(ts) for a, ts in sorted(acts.items())}
    s["base_built"] = sorted(acts.get("Built", []))
    print(f"base: worktree {s['worktree_s']} s, build copied ({s['build_dir_mb']} MB) in "
          f"{s['copy_s']} s, built in {s['base_build_s']} s: {s['base_build']}")
    with open(work / "changed.txt", "w") as f:
        f.write(git(head, "diff", "--name-only", s["base"], s["head"]) + "\n")

    # 2. The tool, at the head's toolchain.
    code, s["tool_build_s"], _ = measured(["lake", "--dir", tool, "build"], head,
                                          work / "tool-build.log")
    if code != 0:
        sys.exit(f"the tool's build exited {code}: {work / 'tool-build.log'}")
    print(f"tool: built in {s['tool_build_s']} s")
    binary = tool / ".lake" / "build" / "bin"

    # 3. The tool's two runs: the modules that differ, then every module.
    env = lake_env(head)
    for name, extra in [("run", []), ("all", ["--all-modules"])]:
        args = [binary / "apidiff", "run", "--base-dir", bw, "--profile", profile,
                "--work", work / name, "--changed", work / "changed.txt",
                "--out", work / f"{name}.delta.json", *extra]
        code, secs, rss = measured(args, head, work / f"{name}.log", env)
        log = (work / f"{name}.log").read_text()
        s[name] = {"exit": code, "s": secs, "rss_gb": rss,
                   "log": [l for l in log.splitlines() if l.startswith("apidiff:")]}
        print(f"{name}: exit {code}, {secs} s, peak RSS {rss} GB")
        for line in s[name]["log"]:
            print(f"  {line}")
        if code != 0:
            fail(f"apidiff run{' ' + ' '.join(extra) if extra else ''} exited {code}:\n{log}")
    if s["run"]["exit"] == 0 and s["all"]["exit"] == 0:
        s["all_same_delta"] = ((work / "run.delta.json").read_bytes()
                               == (work / "all.delta.json").read_bytes())
        if not s["all_same_delta"]:
            fail("--all-modules wrote another delta")
        sel = (work / "run" / "selection.tsv").read_text().splitlines()
        s["selected"] = len(sel)
        s["selected_why"] = {}
        for l in sel:
            why = l.split("\t")[2]
            s["selected_why"][why] = s["selected_why"].get(why, 0) + 1

        # 4. The render.
        code, s["render_s"], _ = measured([binary / "apidiff-render", work / "run.delta.json",
                                           "--format", "markdown"], head, work / "delta.md")
        if code != 0:
            fail(f"apidiff-render exited {code}")
    (work / "summary.json").write_text(json.dumps(s, indent=1) + "\n")
    return s


# --- small: probe 1's downstream case, on a git dependency ------------------------------------


def small(work: Path) -> None:
    sys.path.insert(0, str(HERE.parent))
    import leanSidesCheck as lsc
    work = work.resolve()
    if work.exists():
        shutil.rmtree(work)
    work.mkdir(parents=True)
    toolchain = (lsc.TOOL / "lean-toolchain").read_text().strip()
    print(f"=== small, downstream of a git dependency, {toolchain}")
    base_src, head_src = lsc.sources("downstream")

    # `dep`, a git repository, as Mathlib is to a project downstream of it.
    dep = work / "dep"
    dep.mkdir()
    git(dep, "init", "-q", "-b", "master")
    (dep / "lean-toolchain").write_text(toolchain + "\n")
    (dep / "lakefile.toml").write_text(lsc.DEP_LAKEFILE)
    (dep / ".gitignore").write_text("/.lake\n")
    for f, src in lsc.DEP.items():
        (dep / f).parent.mkdir(parents=True, exist_ok=True)
        (dep / f).write_text(src)
    git(dep, "add", "-A")
    git(dep, "commit", "-q", "-m", "dep")

    # The project's repository: base, then head, each with the manifest `lake update` writes.
    origin = work / "origin"
    origin.mkdir()
    git(origin, "init", "-q", "-b", "master")
    (origin / "lean-toolchain").write_text(toolchain + "\n")
    (origin / "lakefile.toml").write_text(
        lsc.LAKEFILE + f'\n[[require]]\nname = "dep"\ngit = "{dep}"\nrev = "master"\n')
    (origin / ".gitignore").write_text("/.lake\n")
    revs = []
    for label, src in [("base", base_src), ("head", head_src)]:
        for f in origin.glob("Small*"):
            shutil.rmtree(f) if f.is_dir() else f.unlink()
        for f, text in src.items():
            (origin / f).parent.mkdir(parents=True, exist_ok=True)
            (origin / f).write_text(text)
        if label == "base":
            sh(["lake", "update"], origin)
        git(origin, "add", "-A")
        git(origin, "commit", "-q", "-m", label)
        revs.append(git(origin, "rev-parse", "HEAD"))
    base_rev, head_rev = revs
    manifest = json.loads((origin / "lake-manifest.json").read_text())
    print("dep in the manifest: " + json.dumps(
        {k: v for k, v in manifest["packages"][0].items() if k in ("type", "rev", "inputRev")}))

    # The PR's CI: the head, cloned and built. Master's CI: the base, in a clone of its own.
    clones = {}
    for label, rev in [("head", head_rev), ("master", base_rev)]:
        c = work / label
        git(work, "clone", "-q", str(origin), str(c))
        git(c, "checkout", "-q", rev)
        sh(["lake", "build"], c)
        clones[label] = c

    profile = work / "small.toml"
    profile.write_text(lsc.PROFILE)
    s = run(clones["head"], base_rev, profile, work / "probe", lsc.TOOL, [])
    built = set(s["base_built"])
    print(f"the base's build in the worktree built: {', '.join(sorted(built))}")
    for m in ["Small.D"]:
        if m in built:
            fail(f"the base's build built {m}, which the base lacks")

    # The base built from source in its own clone: the same selection and delta.
    ref = work / "probe" / "ref"
    args = ["run", "--base-dir", str(clones["master"]), "--profile", str(profile),
            "--work", str(ref), "--changed", str(work / "probe" / "changed.txt"),
            "--out", str(ref / "delta.json")]
    ref.mkdir()
    code, log, _ = lsc.run_tool(clones["head"], args, lsc.lake_env(clones["head"]))
    if code != 0:
        fail(f"the run on the base's own clone exited {code}:\n{log}")
        return
    for f, g in [("run/selection.tsv", "selection.tsv"), ("run.delta.json", "delta.json")]:
        a, b = (work / "probe" / f).read_bytes(), (ref / g).read_bytes()
        print(f"{g}: the worktree's and the base's own clone's are "
              f"{'the same' if a == b else 'DIFFERENT'}")
        if a != b:
            fail(f"{g} differs between the worktree and the base's own clone")
    sel = {l.split("\t")[0]: l.split("\t")[2]
           for l in (ref / "selection.tsv").read_text().splitlines()}
    want = {"Small": ".olean", "Small.A": ".olean.server", "Small.B": ".olean",
            "Small.C": "the head lacks it"}
    if sel != want:
        fail(f"selected {sel}, not {want}")
    late = [l for l in s["run"]["log"] if "on one side only were not selected" in l]
    print(f"the worktree's stale Small.D: {late[0] if late else 'not seen'}")


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    r = sub.add_parser("run")
    r.add_argument("head", type=Path)
    r.add_argument("base")
    r.add_argument("--profile", type=Path, required=True)
    r.add_argument("--work", type=Path, required=True)
    r.add_argument("--tool", type=Path, default=TOOL)
    r.add_argument("--target", action="append", default=[])
    sm = sub.add_parser("small")
    sm.add_argument("--work", type=Path,
                    default=Path(os.environ.get("TMPDIR", "/tmp")) / "downstream-small")
    a = ap.parse_args()
    if a.cmd == "run":
        run(a.head, a.base, a.profile, a.work, a.tool, a.target)
    else:
        small(a.work)
    if failures:
        print(f"{len(failures)} failure(s)")
        sys.exit(1)
    print("ok")


if __name__ == "__main__":
    main()
