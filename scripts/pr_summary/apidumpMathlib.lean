/-
Copyright (c) 2026 Damiano Testa. All rights reserved.
Released under Apache 2.0 license as described in the file LICENSE.
Authors: Damiano Testa, Bryan Gin-ge Chen
-/
import Lean
import ImportGraph.Imports.ImportGraph
import ImportGraph.Graph.TransitiveClosure
-- The framework, from the core's package (`apidump/`), whose oleans `dump.sh` puts on the
-- search path. Both processes then read their arguments, and later write files, alike.
import ApiDump.Core

/-!
# The API dump's Mathlib script

The part of the API dump that needs code from outside Lean, and so cannot be compiled
cheaply: it runs under `lean --run`, as `dumpReasonableDecls.lean` does. It writes
`DIR/imports.json`: a single-line JSON object mapping each module strictly under a root to the
size of its transitive closure in `Lean.Environment.importGraph`, as `count-trans-deps.py`
writes it.

Fields that need Mathlib's and Batteries' own extensions will be written here too, to
`DIR/api.mathlib.jsonl` (`ApiDump.Core`, *Files*): `import Lean` does not run imported modules'
`initialize` blocks, so this script must import the module that registers each extension it
reads.

`dump.sh` runs it beside the core; by hand, from the mathlib checkout, with the core's package
built:

```
LEAN_PATH="path/to/apidump/.lake/build/lib/lean:$(lake env printenv LEAN_PATH)" \
  lake env lean --run apidumpMathlib.lean --out-dir DIR ROOT [ROOT ...]
```
-/

open Lean ApiDump

/-- Write the transitive-import counts JSON. Keys are strict descendants of
any configured root; non-root boundary leaves are dropped from the key set.
Output format matches `count-trans-deps.py`. -/
def writeImportsDump (env : Environment) (roots : Array Name)
    (outFile : System.FilePath) : IO Nat := do
  let fullGraph := env.importGraph
  -- Drop edges whose source is NOT under any configured root. Non-root
  -- targets survive only as leaves — they have no outgoing edges in the
  -- restricted graph, so they get counted once as a direct import of any
  -- root module that mentions them, but the search does not descend.
  let restricted : NameMap (Array Name) :=
    fullGraph.foldl (init := ({} : NameMap (Array Name))) fun acc src deps =>
      if roots.any (·.isPrefixOf src) then acc.insert src deps
      else acc
  let closure := restricted.transitiveClosure
  -- Restrict to strict descendants of a root (drops the root itself and
  -- any non-root keys that snuck in). Sort by key for deterministic bytes.
  let pairs : Array (String × Json) :=
    closure.foldl (init := #[]) fun acc n s =>
      if roots.any (fun p => p != n && p.isPrefixOf n) then
        acc.push (n.toString, Json.num s.size)
      else acc
  let sorted := pairs.qsort (fun a b => a.1 < b.1)
  let json := Json.mkObj sorted.toList
  IO.FS.writeFile outFile json.compress
  return sorted.size

def usage : String := "usage: apidumpMathlib.lean --out-dir DIR ROOT [ROOT ...]"

unsafe def main (args : List String) : IO UInt32 := do
  let (dir, roots) ← parseArgs usage args
  IO.FS.createDirAll dir
  initSearchPath (← findSysroot)
  enableInitializersExecution
  withImportModules (roots.map ({ module := · })) {} (trustLevel := 1024) fun env => do
    let n ← writeImportsDump env roots (dir / "imports.json")
    IO.println s!"Wrote {n} transitive-import counts to {dir / "imports.json"}"
    return 0
