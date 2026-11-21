/-
Copyright (c) 2026 Damiano Testa. All rights reserved.
Released under Apache 2.0 license as described in the file LICENSE.
Authors: Damiano Testa, Bryan Gin-ge Chen
-/
import ApiDump.Core

/-!
# Names: what each declaration and module is, and where

Declaration rows:

| key | version | empty | meaning |
|-----|---------|-------|---------|
| `n` | 1 | — | declaration name (the key) |
| `k` | 1 | — | kind: `thm` / `def` / `ax` / `ind` / `ctor` / `rec` / `opaq` / `quot` |
| `m` | 1 | — | defining module |

Module rows:

| key | version | empty | meaning |
|-----|---------|-------|---------|
| `mod` | 1 | — | module name (the key) |
-/

open Lean

namespace ApiDump.Names

/-- The names used in the `k` field. -/
def declKind : ConstantInfo → String
  | .axiomInfo _ => "ax" | .defnInfo _ => "def" | .thmInfo _ => "thm"
  | .opaqueInfo _ => "opaq" | .quotInfo _ => "quot"
  | .inductInfo _ => "ind" | .ctorInfo _ => "ctor" | .recInfo _ => "rec"

def feature : Feature where
  name := "names"
  fields := [("k", 1), ("m", 1)]
  setup env := do
    return (env, {
      decl := fun d => do
        let env ← getEnv
        return [("k", toJson (declKind d.info)),
          ("m", toJson ((sourceModule? env d.name).getD .anonymous).toString)] })

end ApiDump.Names
