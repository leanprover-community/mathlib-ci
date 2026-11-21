/-
Copyright (c) 2026 Damiano Testa. All rights reserved.
Released under Apache 2.0 license as described in the file LICENSE.
Authors: Damiano Testa, Bryan Gin-ge Chen
-/
import Lean

/-!
# The API dump's framework

What every process of the API dump shares: which declarations and modules are dumped, and how
a file is laid out. The fields themselves come from features (`ApiDump.Names`, and others as
they are added), each a list of fields and a function from a declaration or a module to its
values.

`Main.lean` runs the features that need only `import Lean`, compiled, and writes `api.jsonl`.
`../apidumpMathlib.lean` runs under `lean --run` and imports Mathlib's and Batteries' own
code. It imports this module, so that both processes share the framework; for now it writes
only `imports.json`. `../dump.sh` runs the two at once.

## Files

Every file is JSON Lines: a header, then a row per declaration, sorted by name, then a row per
module, sorted by name.

* The header is `{"schema": 1, "fields": {...}}`. `schema` is the version of the format as a
  whole: the header, the two kinds of row, and the keys `n` and `mod` that identify them.
  `fields` maps each key the rows use to its version, which is bumped whenever its values stop
  being comparable with the old ones.
* A declaration row is keyed by `n`, its name; a module row by `mod`.
* A row leaves out a field whose value is the empty one (each feature's table gives it).
* `api.jsonl` has a row for every declaration and module. Any other file leaves out a row that
  would hold nothing but its key, and is read by merging its rows into `api.jsonl`'s by key.

A file's fields are only ever compared with the same field at the same version in the other
side's dump, which may be a `master` artifact up to 90 days old. So `n` and `mod` stay at
version 1, and a reader goes on reading every `schema` up to its own.
-/

open Lean

namespace ApiDump

/-! ## Which declarations and modules -/

/-- A constant is "reasonable" iff it is not `private`, not `unsafe`, and not
flagged as an internal detail (`Lean.Name.isInternalDetail`). -/
def isReasonable (n : Name) (ci : ConstantInfo) : Bool :=
  !n.isInternalDetail && !isPrivateName n && !ci.isUnsafe

/-- The `Name` of the module in which `n` is defined, or `none` if `n` has no
source module (e.g. it was synthesised in the current "input" module). -/
def sourceModule? (env : Environment) (n : Name) : Option Name := do
  let idx ← env.getModuleIdxFor? n
  env.allImportedModuleNames[idx.toNat]?

/-- True iff `m` is `prefix.<...>` (or `prefix` itself) for some `prefix` in `roots`.
An empty `roots` accepts everything. -/
def underAnyRoot (roots : Array Name) (m : Name) : Bool :=
  roots.isEmpty || roots.any (·.isPrefixOf m)

/-- True iff `n`'s source module is `prefix.<...>` for some `prefix` in `roots`.
An empty `roots` accepts everything. -/
def inAnyRoot (env : Environment) (roots : Array Name) (n : Name) : Bool :=
  if roots.isEmpty then true
  else match sourceModule? env n with
    | none   => false
    | some m => underAnyRoot roots m

/-- A reasonable declaration under the roots, with its name rendered once. -/
structure ReasonableDecl where
  str  : String
  name : Name
  info : ConstantInfo

/-- Iterate the constants once and collect the reasonable declarations under the roots,
sorted by name. Every process lists these, so every file's rows are for the same names. -/
def reasonableDecls (env : Environment) (roots : Array Name) : Array ReasonableDecl :=
  let decls := env.constants.fold (init := (#[] : Array ReasonableDecl)) fun acc n ci =>
    if isReasonable n ci && inAnyRoot env roots n then
      acc.push { str := n.toString, name := n, info := ci }
    else acc
  decls.qsort (·.str < ·.str)

/-- The modules under the roots, sorted by name. -/
def rootModules (env : Environment) (roots : Array Name) : Array Name :=
  env.allImportedModuleNames.filter (underAnyRoot roots) |>.qsort (·.toString < ·.toString)

/-! ## Features -/

/-- A row: key-value pairs, leaving out empty values. -/
abbrev Row := List (String × Json)

/-- A feature's reads, set up on one environment. -/
structure Reader where
  /-- The feature's fields in a declaration's row. -/
  decl : ReasonableDecl → CoreM Row := fun _ => pure []
  /-- The feature's fields in a module's row. -/
  module : Name → CoreM Row := fun _ => pure []

/-- A feature's part of one process's dump. -/
structure Feature where
  name   : String
  /-- The fields it writes, with their versions. -/
  fields : List (String × Nat)
  /-- Load what the feature reads from the environment, which it may extend. -/
  setup  : Environment → IO (Environment × Reader)

/-- The format of every file: the header, and rows keyed by `n` or `mod`. -/
def apiSchema : Nat := 1

/-- The keys, at the only version they have. -/
def keyFields : List (String × Nat) := [("n", 1), ("mod", 1)]

/-! ## Writing a file -/

/-- Write one file: the header, then the rows. With `sparse`, a row with nothing but its key is
not written. Returns how many rows were written. -/
def writeDumpFile (outFile : System.FilePath) (fields : List (String × Nat))
    (rows : Array Row) (sparse : Bool) : IO Nat := do
  let header := Json.mkObj [("schema", toJson apiSchema),
    ("fields", Json.mkObj (fields.map fun (k, v) => (k, toJson v)))]
  IO.FS.withFile outFile .write fun h => do
    h.putStrLn header.compress
    let mut written := 0
    for r in rows do
      if sparse && r.length ≤ 1 then continue
      h.putStrLn (Json.mkObj r).compress
      written := written + 1
    return written

/-- Run the features over the reasonable declarations and the modules under the roots, and
write one file (*Files*). Returns how many declarations and modules there were, and how many
rows were written. -/
def dump (env : Environment) (roots : Array Name) (features : List Feature)
    (outFile : System.FilePath) (sparse : Bool) : IO (Nat × Nat × Nat) := do
  let decls := reasonableDecls env roots
  let mods := rootModules env roots
  let mut env := env
  let mut readers : Array Reader := #[]
  for f in features do
    let (env', r) ← f.setup env
    env := env'
    readers := readers.push r
  let walk : CoreM (Array Row) := do
    let mut rows := #[]
    for d in decls do
      let mut row : Row := [("n", toJson d.str)]
      for r in readers do
        row := row ++ (← r.decl d)
      rows := rows.push row
    for m in mods do
      let mut row : Row := [("mod", toJson m.toString)]
      for r in readers do
        row := row ++ (← r.module m)
      rows := rows.push row
    return rows
  let (rows, _) ← walk.toIO { fileName := "<apidump>", fileMap := default } { env }
  let written ← writeDumpFile outFile (keyFields ++ features.flatMap (·.fields)) rows sparse
  return (decls.size, mods.size, written)

/-- `--out-dir DIR ROOT [ROOT ...]`, the arguments both processes take. -/
def parseArgs (usage : String) : List String → IO (System.FilePath × Array Name)
  | "--out-dir" :: dir :: roots@(_ :: _) =>
    if roots.any (·.startsWith "-") then throw <| IO.userError usage
    else return (dir, roots.toArray.map (·.toName))
  | _ => throw <| IO.userError usage

end ApiDump
