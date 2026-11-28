import ApiDiffRender

/-!
    apidiff-render DELTA [--format text|markdown] [--sha SHA] [--repo OWNER/REPO]
                         [--pr N [--base-sha SHA] | --commit-diff] [--all]
                         [--max-items-per-class N] [--max-statement-diffs N]
                         [--max-linked-section N]

Reads a delta, or `-` for standard input, and prints it as text or as the Markdown of the PR
comment's section. It reads nothing else. `--sha` is the head commit, for the stamp and for links
into files the diff does not show. Names link into the PR's Files changed tab with `--pr`, or
into the commit's own page with `--commit-diff`, whose diff is the comparison's when the base is
the commit's parent. `--all` lists noise in full in the text.

Exits 0 having printed the rendering, 1 if the delta cannot be read or rendered, and 2 on a bad
command line.
-/

open ApiDiff.Render

partial def readAll (s : IO.FS.Stream) (acc : ByteArray := .empty) : IO ByteArray := do
  let chunk ← s.read 65536
  if chunk.isEmpty then return acc else readAll s (acc ++ chunk)

def main (args : List String) : IO UInt32 := do
  if args.contains "--help" || args.contains "-h" then
    IO.println usage
    return 0
  let (path, opts) ← match Options.parse args with
    | .ok r => pure r
    | .error e => IO.eprintln s!"apidiff-render: {e}\n{usage}"; return 2
  let bytes ← try
      if path == "-" then readAll (← IO.getStdin) else IO.FS.readBinFile path
    catch _ =>
      IO.eprintln "apidiff-render: the delta could not be read"
      return 1
  match renderDelta opts bytes with
  | .ok out =>
    let stdout ← IO.getStdout
    stdout.putStr out
    stdout.flush
    return 0
  | .error e =>
    IO.eprintln s!"apidiff-render: the delta: {e}"
    return 1
