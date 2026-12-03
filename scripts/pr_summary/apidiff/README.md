# apidiff

What changed in a Lean project's API between two commits, read from both sides' oleans, and
rendered as the `Declarations diff (Lean)` section of mathlib's PR-summary comment or as text.
It replaces `../dumpReasonableDecls.lean` and `../declsDiff.py`'s analysis once it is wired up.

`apidiff run` reads both sides and compares them: so far with one feature, names, which finds
the declarations and modules gone, new or moved and the changes of kind. It prints the result as
text, or writes it as a delta, the JSON that `apidiff-render` reads and renders as the comment's
Markdown or as text.

* **`ApiDiffRender`**, the rendering library, imports only `Init` and `Std`, so that
  `apidiff-render`, which the posting workflow runs, links nothing of `Lean` and stays a
  binary of a few MB. It is trusted code run on untrusted data: the delta is written in the PR's
  own CI job, so every string in it is escaped or put in code.
* **`ApiDiff`**, the analysis library, imports `Lean`, and `Lake` for its TOML parser and its
  hashes.
  * **Both sides in one process.** `apidiff run`, in a checkout with the head's oleans, imports
    the head's environment and the **base view**: the head's build, with the base's own files
    for every module whose olean files differ from the head's. So the base needs no checkout or
    build, only its **index** (`ApiDiff/Index.lean`), which names each module's archive and the
    Lake hashes of its three olean files, and Cache's archives of the modules that differ
    (`ApiDiff/Base.lean`).
  * **Without an index,** `apidiff run --base-commit REV` makes REV's itself
    (`ApiDiff/Commit.lean`). It computes the name of each module's archive from REV's source in
    git, as `lake exe cache` does, and fetches the archives whose names differ from the head's
    to hash their files. REV is not checked out.
  * **Only those modules' declarations are compared** (`ApiDiff/Sides.lean`): every other module
    is the same bytes on both sides. Every declaration is still counted.
  * **The engine** (`ApiDiff/Engine.lean`) runs the features' steps in phases, Prepare, Explain,
    Compare, Rollup, Annotate, Fold and Summarise, and writes the delta
    (`ApiDiff/Delta.lean`). Each feature is a module of `ApiDiff/Features/`, made fresh for each
    run with its own state; names (`Names.lean`) is the first.
* **The profile,** `profiles/mathlib.toml` by default, names the roots, the features, what a
  headline vouches for, what each finding weighs, and where the cache serves archives
  (`ApiDiff/Profile.lean`).
* **No `lean-toolchain`.** The package is built with the toolchain of the checkout whose oleans
  it reads, since only that toolchain can import them, so it must build at each one
  (`ApiDiff/Compat.lean` bridges where Lean's API differs). Build it from a mathlib checkout,
  whose `lean-toolchain` elan then uses, and run `apidiff` under `lake env` there, for the
  checkout's search path:

  ```bash
  lake --dir path/to/scripts/pr_summary/apidiff build
  lake env path/to/scripts/pr_summary/apidiff/.lake/build/bin/apidiff run --base-commit REV
  ```

* **Tests:** `lake test` renders the deltas in `test/render/` and compares the output with the
  expected files there (`test/render/README.md`). mathlib-ci's `test_apidiff.yml` builds the
  package at mathlib4 master's toolchain and runs them, every week and on each change here.

## On your own branch

What `apidiff` says of a mathlib4 branch against the master commit it starts from, in a checkout
of the branch:

```bash
lake exe cache get                           # the head's oleans; `lake build` for what CI has not built
git fetch https://github.com/leanprover-community/mathlib4.git master
BASE=$(git merge-base HEAD FETCH_HEAD)
APIDIFF=path/to/mathlib-ci/scripts/pr_summary/apidiff
lake --dir "$APIDIFF" build
lake env "$APIDIFF/.lake/build/bin/apidiff" run --base-commit "$BASE"
```

It prints the result as text. `--out delta.json`, then `apidiff-render delta.json --format
markdown`, gives the comment's section instead.

* **The base must be a commit that mathlib4's CI built:** its archives come from master's cache.
  CI builds only the last commit of a bors batch, so a base inside a batch has none, and the
  run stops when the fetch fails. Use the batch's last commit, or `--base-dir` with a build of
  the base.
* **The base and the head must have the same toolchain and dependencies.** A branch that has
  merged master since a bump has its merge base after the bump, as it should. A branch that
  bumps either itself stops the run: that is not handled yet.
* **What it costs:** the archives of every module downstream of a changed one, fetched once
  to learn whether its files changed (into `.lake/apidiff`, never into Cache's directory, and
  taken from Cache's directory when they are there), and two imports of `Mathlib`, which take
  about 6 GB of memory.

## Commands

```
apidiff index LOOKUP [--out FILE] [--profile FILE]
apidiff run [--base-commit REV] [--base-index FILE | --base-dir DIR] [--changed FILE]
            [--out DELTA] [--all-modules] [--profile FILE] [--work DIR]
apidiff explain NAME [run's options but --out]

apidiff-render DELTA [--format text|markdown] [--sha SHA] [--repo OWNER/REPO]
                     [--pr N [--base-sha SHA] | --commit-diff] [--all]
                     [--max-items-per-class N] [--max-statement-diffs N]
                     [--max-linked-section N]
```

* `apidiff index` writes the checkout's index, from its build and LOOKUP, the output of
  `lake exe cache lookup Mathlib 'Mathlib.+'`, which must list the profile's roots.
* `apidiff run` reads the base from an index, fetching the archives it needs from
  `MATHLIB_CACHE_DIR` or the profile's URL; or from a project built in DIR; or, given neither,
  from commit REV, whose index it makes and writes to `WORK/base.idx`. It stops if the base was
  built with another toolchain or another revision of a dependency, or if an archive does not
  hold the files the index names. Then it compares the two sides, and prints the result as
  text, or writes the delta to DELTA (`-` for standard output).
  * Whether a module's file is in the diff, which decides where the comment's links go, comes
    from `--changed FILE`, the diff's paths one a line, or else `git diff --name-only REV
    HEAD`. Without either, the delta says it is not known, and the comment links into the diff
    as for a file in it.
  * `--all-modules` compares every declaration, not only those of the modules that differ. It
    can only give the same delta, more slowly; the checks use it to show that.
  * It writes `WORK/selection.tsv` (WORK is `.lake/apidiff` by default), and says on standard
    error what it selected, fetched, imported and compared.
* `apidiff explain` runs as `run` does, and prints what each side's environment says of a
  declaration or a module, and which step made each link and item that lists it, names it or
  carries it.
* `apidiff-render` reads a delta and nothing else.
