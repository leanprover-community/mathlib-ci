/-
Copyright (c) 2026 Damiano Testa. All rights reserved.
Released under Apache 2.0 license as described in the file LICENSE.
Authors: Damiano Testa, Bryan Gin-ge Chen
-/
import ApiDump

/-!
# The API dump's core

Writes `DIR/api.jsonl`: the fields of every feature that needs only `import Lean`, for every
reasonable declaration and every module under the roots (`ApiDump.Core`, *Files*). It is
compiled, so that it takes seconds rather than minutes on all of `Mathlib`. `../dump.sh` builds
and runs it; by hand, from the mathlib checkout:

```
lake --dir path/to/apidump build
lake env path/to/apidump/.lake/build/bin/apidump --out-dir DIR ROOT [ROOT ...]
```
-/

open Lean ApiDump

/-- The features this process writes, in the order their fields appear in a row. -/
def features : List Feature := [Names.feature]

def usage : String := "usage: apidump --out-dir DIR ROOT [ROOT ...]"

unsafe def main (args : List String) : IO UInt32 := do
  let (dir, roots) ← parseArgs usage args
  IO.FS.createDirAll dir
  initSearchPath (← findSysroot)
  withImportModules (roots.map ({ module := · })) {} (trustLevel := 1024) fun env => do
    let (nd, nm, _) ← dump env roots features (dir / "api.jsonl") (sparse := false)
    IO.println s!"Wrote the core fields of {nd} declarations and {nm} modules to {dir / "api.jsonl"}"
    return 0
