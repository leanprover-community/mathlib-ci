# apidiff

What changed in a Lean project's API between two commits, read from both sides' oleans, and
rendered as the `Declarations diff (Lean)` section of mathlib's PR-summary comment or as text.
It replaces `../dumpReasonableDecls.lean` and `../declsDiff.py`'s analysis once it is wired up.

So far it holds the rendering: `apidiff-render` reads a delta, the JSON that the analysis writes,
and prints its Markdown or text. The analysis, `apidiff`, comes next.

* **`ApiDiffRender`**, the rendering library, imports only `Init` and `Std`, so that
  `apidiff-render`, which the posting workflow runs, links nothing of `Lean` and stays a
  binary of a few MB. It is trusted code run on untrusted data: the delta is written in the PR's
  own CI job, so every string in it is escaped or put in code.
* **No `lean-toolchain`.** The package is built with the toolchain of the checkout whose oleans
  it reads, since only that toolchain can import them, so it must build at each one. Build it
  from a mathlib checkout, whose `lean-toolchain` elan then uses:

  ```bash
  lake --dir path/to/scripts/pr_summary/apidiff build
  ```

* **Tests:** `lake test` renders the deltas in `test/render/` and compares the output with the
  expected files there (`test/render/README.md`).

```
apidiff-render DELTA [--format text|markdown] [--sha SHA] [--repo OWNER/REPO]
                     [--pr N [--base-sha SHA] | --commit-diff] [--all]
                     [--max-items-per-class N] [--max-statement-diffs N]
                     [--max-linked-section N]
```
