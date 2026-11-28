import ApiDiffRender

/-!
    render-test DIR [--write]

Renders each delta `DIR/NAME.json` in every variant below and compares the result with
`DIR/NAME.VARIANT`, where that file exists. `--write` writes every variant instead. `lake test`
runs it on `test/render`, whose expected renderings the Python of `api-fingerprint/core` wrote
(`test/render/README.md`). Exits 1 if any rendering differs, or if there is none to check.
-/

open ApiDiff.Render

def headSha := "0123456789abcdef0123456789abcdef01234567"
def baseSha := "fedcba9876543210fedcba9876543210fedcba98"

/-- Each variant's file suffix and its command line, less the delta. -/
def variants : List (String × List String) := [
  ("text.txt", ["--format", "text"]),
  ("all.txt", ["--format", "text", "--all"]),
  ("plain.md", ["--format", "markdown", "--sha", headSha]),
  ("pr.md", ["--format", "markdown", "--sha", headSha, "--pr", "1", "--base-sha", baseSha]),
  ("commit.md", ["--format", "markdown", "--sha", headSha, "--commit-diff"]),
  ("low.md", ["--format", "markdown", "--sha", headSha, "--pr", "1", "--base-sha", baseSha,
    "--max-linked-section", "2000"])]

def main (args : List String) : IO UInt32 := do
  let some dir := args.head? | IO.eprintln "usage: render-test DIR [--write]"; return 2
  let write := args.contains "--write"
  let mut cases := (← System.FilePath.readDir dir).filter (·.fileName.endsWith ".json")
  cases := cases.qsort (·.fileName < ·.fileName)
  let mut checked := 0
  let mut differ := 0
  for c in cases do
    let stem := (c.path.fileStem).getD c.fileName
    let bytes ← IO.FS.readBinFile c.path
    for (suffix, opts) in variants do
      let expected := System.FilePath.mk dir / s!"{stem}.{suffix}"
      let some (_, o) := (Options.parse ("-" :: opts)).toOption | throw (.userError "a variant")
      let got := match renderDelta o bytes with
        | .ok s => s
        | .error e => s!"error: {e}\n"
      if write then
        IO.FS.writeFile expected got
      else if ← expected.pathExists then
        checked := checked + 1
        if (← IO.FS.readFile expected) != got then
          differ := differ + 1
          IO.println s!"DIFFERS: {stem}.{suffix}"
  if write then
    IO.println s!"wrote {cases.size * variants.length} renderings"
    return 0
  IO.println s!"{checked} renderings checked, {differ} differ"
  return if checked == 0 || differ > 0 then 1 else 0
