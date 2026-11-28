# apidiff

What changed in a Lean project's API between two commits, read from both sides' oleans, and
rendered as the `Declarations diff (Lean)` section of mathlib's PR-summary comment or as text.
It replaces `../dumpReasonableDecls.lean` and `../declsDiff.py`'s analysis once it is wired up.

So far it holds the rendering, and the analysis's reading of both sides: `apidiff-render` reads
a delta, the JSON that the analysis writes, and prints its Markdown or text; `apidiff` reads the
head's environment and the base's. The analysis itself, which writes the delta, comes next.

* **`ApiDiffRender`**, the rendering library, imports only `Init` and `Std`, so that
  `apidiff-render`, which the posting workflow runs, links nothing of `Lean` and stays a
  binary of a few MB. It is trusted code run on untrusted data: the delta is written in the PR's
  own CI job, so every string in it is escaped or put in code.
* **`ApiDiff`**, the analysis library, imports `Lean`, and `Lake` for its TOML parser and its
  hashes. `apidiff run`, in a checkout with the head's oleans, imports the head's environment
  and the **base view**: the head's build, with the base's own files for every module whose
  olean files differ from the head's. So the base needs no checkout or build, only its **index**
  (`ApiDiff/Index.lean`), which names each module's archive and the Lake hashes of its three
  olean files, and Cache's archives of the modules that differ (`ApiDiff/Base.lean`).
* **The profile,** `profiles/mathlib.toml` by default, names the roots and where the cache
  serves archives (`ApiDiff/Profile.lean`).
* **No `lean-toolchain`.** The package is built with the toolchain of the checkout whose oleans
  it reads, since only that toolchain can import them, so it must build at each one. Build it
  from a mathlib checkout, whose `lean-toolchain` elan then uses, and run `apidiff` under
  `lake env` there, for the checkout's search path:

  ```bash
  lake --dir path/to/scripts/pr_summary/apidiff build
  lake env path/to/scripts/pr_summary/apidiff/.lake/build/bin/apidiff run --base-index BASE.idx
  ```

* **Tests:** `lake test` renders the deltas in `test/render/` and compares the output with the
  expected files there (`test/render/README.md`).

```
apidiff index LOOKUP [--out FILE]
apidiff run (--base-index FILE | --base-dir DIR) [--profile FILE] [--work DIR]

apidiff-render DELTA [--format text|markdown] [--sha SHA] [--repo OWNER/REPO]
                     [--pr N [--base-sha SHA] | --commit-diff] [--all]
                     [--max-items-per-class N] [--max-statement-diffs N]
                     [--max-linked-section N]
```

* `apidiff index` writes the checkout's index, from its build and LOOKUP, the output of
  `lake exe cache lookup 'Mathlib.+'`.
* `apidiff run` reads the base from an index, fetching the archives it needs from
  `MATHLIB_CACHE_DIR` or the profile's URL, or from a project built in DIR. It writes
  `WORK/selection.tsv` (WORK is `.lake/apidiff` by default) and says what it selected, fetched
  and imported. It stops if the base was built with another toolchain or another revision of a
  dependency, or if an archive does not hold the files the index names.
