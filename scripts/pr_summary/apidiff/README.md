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
  lake env path/to/scripts/pr_summary/apidiff/.lake/build/bin/apidiff run --base-index BASE.idx
  ```

* **Tests:** `lake test` renders the deltas in `test/render/` and compares the output with the
  expected files there (`test/render/README.md`).

```
apidiff index LOOKUP [--out FILE]
apidiff run (--base-index FILE | --base-dir DIR) [--changed FILE | --base-commit REV]
            [--out DELTA] [--all-modules] [--profile FILE] [--work DIR]
apidiff explain NAME (--base-index FILE | --base-dir DIR) [run's options but --out]

apidiff-render DELTA [--format text|markdown] [--sha SHA] [--repo OWNER/REPO]
                     [--pr N [--base-sha SHA] | --commit-diff] [--all]
                     [--max-items-per-class N] [--max-statement-diffs N]
                     [--max-linked-section N]
```

* `apidiff index` writes the checkout's index, from its build and LOOKUP, the output of
  `lake exe cache lookup 'Mathlib.+'`.
* `apidiff run` reads the base from an index, fetching the archives it needs from
  `MATHLIB_CACHE_DIR` or the profile's URL, or from a project built in DIR. It stops if the
  base was built with another toolchain or another revision of a dependency, or if an archive
  does not hold the files the index names. Then it compares the two sides, and prints the result
  as text, or writes the delta to DELTA (`-` for standard output).
  * Whether a module's file is in the diff, which decides where the comment's links go, comes
    from `--changed FILE`, the diff's paths one a line, or `git diff --name-only REV HEAD`.
    Without either, the delta says it is not known, and the comment links into the diff as for
    a file in it.
  * `--all-modules` compares every declaration, not only those of the modules that differ. It
    can only give the same delta, more slowly; the checks use it to show that.
  * It writes `WORK/selection.tsv` (WORK is `.lake/apidiff` by default), and says on standard
    error what it selected, fetched, imported and compared.
* `apidiff explain` runs as `run` does, and prints what each side's environment says of a
  declaration or a module, and which step made each link and item that lists it, names it or
  carries it.
* `apidiff-render` reads a delta and nothing else.
