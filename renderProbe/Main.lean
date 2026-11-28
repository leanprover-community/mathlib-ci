import RenderProbe

/-!
    render DELTA [--sha SHA] [--pr N] [--repo OWNER/REPO] [--base-sha SHA] [--time]

`apidiff render DELTA --format markdown`, ported: writes the Markdown of the PR comment's
section to standard output. `--time` writes each phase's wall time, in ms, to standard error.
-/

open RenderProbe

def main (args : List String) : IO UInt32 := do
  let rec opts : List String → List (String × String) → Option String × List (String × String)
    | "--time" :: rest, acc => let (p, o) := opts rest acc; (p, ("--time", "") :: o)
    | k :: v :: rest, acc => if k.startsWith "--" then opts rest ((k, v) :: acc) else
        let (_, o) := opts (v :: rest) acc; (some k, o)
    | [k], acc => (some k, acc)
    | [], acc => (none, acc)
  let (path, o) := opts args []
  let get (k : String) : Option String := (o.find? (·.1 == k)).map (·.2)
  let some path := path | IO.eprintln "usage: render DELTA [--sha SHA] [--pr N] [--time]"; return 2
  let timed := (get "--time").isSome
  let t0 ← IO.monoMsNow
  let bytes ← IO.FS.readBinFile path
  let t1 ← IO.monoMsNow
  let j ← match RenderProbe.parse bytes with
    | .ok j => pure j
    | .error e => IO.eprintln s!"render: the delta: {e}"; return 1
  let t2 ← IO.monoMsNow
  let v ← match View.ofJson j with
    | .ok v => pure v
    | .error e => IO.eprintln s!"render: {e}"; return 1
  let t3 ← IO.monoMsNow
  let repo := (get "--repo").getD "leanprover-community/mathlib4"
  let links := (get "--pr").bind String.toNat? |>.map fun pr =>
    Links.forPr repo pr (get "--sha") (get "--base-sha")
  let out := renderMarkdown v (get "--sha") links {}
  let stdout ← IO.getStdout
  stdout.putStr out
  stdout.flush
  let t4 ← IO.monoMsNow
  if timed then
    IO.eprintln s!"read {t1 - t0} parse {t2 - t1} view {t3 - t2} render+write {t4 - t3} ms; \
      {bytes.size} bytes, {v.items.size} items"
  return 0
