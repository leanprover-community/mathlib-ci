# The renderer's test cases

`lake test` renders each `NAME.json` here in the variants `RenderTest.lean` lists, and compares
each with `NAME.VARIANT` where that file exists.

* **`r-*`** are real PRs' deltas at names' fields: #44239 (modules deleted), #45277 (removals,
  additions and noise), #45302 (moves) and #46196 (no API change).
* **`edges`** reaches what no recording does: warnings, a folded item flagged, every kind of
  child, files left out, modules outside the diff and renamed, lines on the base's side, names
  with backticks, spaces and Greek, notes that need escaping or cutting, more items than the
  caps, and noise past its cut. **`dupkeys`** has keys given twice. **`headline-*`** are the
  headlines no recording reaches.
* **`hostile-titles`** has HTML in its titles, shape and count words, and control characters in
  its names and notes. **`bad-*`** are deltas the renderer refuses, each with its message.

The expected renderings of the first three groups are the Python's, from
`api-fingerprint/core`'s `apidiff render`: the Lean renderer is its port, and wrote the same bytes
on all 35 recordings and on deltas of all of Mathlib. The last two groups' are the Lean renderer's
own, where it means to differ from the Python, which took titles from its own code and read JSON
with `json.loads`. All were written by the prototype's `leanRenderCheck.py --write-tests`, on
the branch `prototype/api-fingerprint`.

An intended change of output is written with `lake exe render-test test/render --write`, and
its diff read before it is committed.
