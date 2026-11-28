import Lean.Data.Json.Parser

/-! `leanjson DELTA`: how long `Lean.Json.parse` takes on a delta, for comparison with the
probe's own reader. -/

def main (args : List String) : IO UInt32 := do
  let some path := args.head? | IO.eprintln "usage: leanjson DELTA"; return 2
  let t0 ← IO.monoMsNow
  let s ← IO.FS.readFile path
  let t1 ← IO.monoMsNow
  match Lean.Json.parse s with
  | .ok j =>
    let t2 ← IO.monoMsNow
    let n := match j.getObjVal? "items" with
      | .ok (.arr a) => a.size
      | _ => 0
    IO.eprintln s!"read {t1 - t0} parse {t2 - t1} ms; {n} items"
    return 0
  | .error e => IO.eprintln s!"leanjson: {e}"; return 1
