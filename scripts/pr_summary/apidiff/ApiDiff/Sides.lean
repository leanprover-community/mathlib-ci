import Lean.Meta.Match.MatcherInfo
import Lean.DeclarationRange
import Lean.ResolveName
import Lean.CoreM
import Std.Data.HashMap
import ApiDiff.Compat

/-!
# What each side says of its declarations

Both sides are environments in this process: the head's, and the base view (`ApiDiff.Base`). The
analysis reads them through a `Side`: the declarations it compares, with the facts names reads,
and the modules under the roots.

* **Which declarations count** is the dumper's rule: reasonable (not private, not unsafe, not an
  internal detail) and defined in a module under the roots.
* **Which are compared:** only those of the modules the caller names, the modules whose olean
  files differ between the sides or which one side lacks. A module whose three files have the
  same hashes is the same bytes on both sides, so none of its declarations is gone, new or
  changed. Every declaration that counts is still counted, for the headline.
* **The facts** of a compared declaration come from its `ConstantInfo` (`k`), its module index
  (`m`), `isReservedName` once the matchers are loaded (`rs`), and `findDeclarationRanges?`
  (`l`). Names are kept as strings, as `Name.toString` writes them, since the delta lists them so
  and sorts them as strings.
* **An extension read as empty** leaves out the fields it feeds (`Side.counts`), as the dumper
  does: a toolchain bump can make an extension read as nothing rather than fail to compile.
-/

namespace ApiDiff

open Lean

/-- A constant is "reasonable" iff it is not `private`, not `unsafe`, and not flagged as an
internal detail (`Lean.Name.isInternalDetail`): the dumper's rule. -/
def isReasonable (n : Name) (ci : ConstantInfo) : Bool :=
  !n.isInternalDetail && !isPrivateName n && !ci.isUnsafe

/-- `m` is a root or under one. -/
def underAnyRoot (roots : Array Name) (m : Name) : Bool :=
  roots.any (·.isPrefixOf m)

/-- The names used in the `k` field. -/
def declKind : ConstantInfo → String
  | .axiomInfo _ => "ax" | .defnInfo _ => "def" | .thmInfo _ => "thm"
  | .opaqueInfo _ => "opaq" | .quotInfo _ => "quot"
  | .inductInfo _ => "ind" | .ctorInfo _ => "ctor" | .recInfo _ => "rec"

/-- What names reads of a declaration. -/
structure Decl where
  name : Name
  /-- `k`: its kind. -/
  kind : String
  /-- `m`: its module. -/
  module : String
  /-- `rs`: a reserved name realised on demand (`foo.eq_1`, `foo.congr_simp`). -/
  rs : Bool
  /-- `l`: the line of its name in its source. Where it is, not what it is: never compared. -/
  line : Option Nat
  deriving Inhabited

structure Side where
  /-- `base` or `head`, for messages. -/
  label : String
  /-- The environment, with the matchers loaded. -/
  env : Environment
  /-- The compared declarations, by name. -/
  decls : Std.HashMap String Decl
  /-- How many declarations count, compared or not. -/
  count : Nat
  /-- The modules under the roots, by name. -/
  modules : Std.HashMap String Name
  /-- How many entries each extension that feeds a field has, by the name the warning uses. -/
  counts : Array (String × Nat)
  /-- The fields left out of the facts (`Side.without`). -/
  omitted : Array String := #[]

/-- The extensions read, each with the fields left out if it reads as empty on a side. -/
def fedBy : Array (String × Array String) :=
  #[("matchers", #["rs"]), ("declaration ranges", #["l"])]

/-- How many entries an extension's imported modules hold. -/
def importedCount {α β σ : Type} [Inhabited σ] (ext : PersistentEnvExtension α β σ)
    (env : Environment) : Nat :=
  (ext.toEnvExtension.getState (asyncMode := .sync) env).importedEntries.foldl (· + ·.size) 0

/-- Run one extension's import hook over its stored entries and install the result, as the full
import does for every extension. Returns how many entries it read. -/
def loadExt {α β σ : Type} [Inhabited σ] (ext : PersistentEnvExtension α β σ)
    (env : Environment) : IO (Environment × Nat) := do
  let s := ext.toEnvExtension.getState (asyncMode := .sync) env
  let state ← ext.addImportedFn s.importedEntries { env, opts := {} }
  return (setUnlogged% ext.toEnvExtension env { s with state }, importedCount ext env)

/-- A module's name as the delta writes it. -/
def moduleKey (m : Name) : String := m.toString

/-- The facts of `n`, a declaration of `env` in module `m`. -/
def declFacts (n : Name) (ci : ConstantInfo) (m : Name) : CoreM Decl := do
  -- The name's line, not the docstring's, so that a link lands on `theorem foo`.
  -- `findDeclarationRanges?` gives a recursor its inductive's range.
  let line := (← findDeclarationRanges? n).map (·.selectionRange.pos.line)
  return { name := n, kind := declKind ci, module := moduleKey m, rs := isReservedName (← getEnv) n,
           line }

def runCore (env : Environment) (x : CoreM α) : IO α := do
  let (a, _) ← x.toIO { fileName := "<apidiff>", fileMap := default } { env }
  return a

/-- The module that defines `n`, if it is imported. -/
def moduleOf? (env : Environment) (n : Name) : Option Name := do
  let idx ← env.getModuleIdxFor? n
  env.allImportedModuleNames[idx.toNat]?

/-- One side, from its environment: every declaration that counts, the facts of those in the
modules `compared` accepts, and the modules under `roots`. -/
def Side.read (label : String) (env : Environment) (roots : Array Name) (compared : Name → Bool) :
    IO Side := do
  -- `isReservedName` recognises a matcher's equations only once matchers are loaded.
  let (env, matchers) ← loadExt Meta.Match.Extension.extension env
  let mods := env.allImportedModuleNames
  let (count, picked) := env.constants.fold (init := (0, (#[] : Array (Name × ConstantInfo × Name))))
    fun (k, acc) n ci =>
      if !isReasonable n ci then (k, acc) else
      match env.getModuleIdxFor? n with
      | none => (k, acc)
      | some idx =>
        let m := mods[idx.toNat]!
        if !underAnyRoot roots m then (k, acc)
        else (k + 1, if compared m then acc.push (n, ci, m) else acc)
  let facts ← runCore env <| picked.mapM fun (n, ci, m) => declFacts n ci m
  let mut decls : Std.HashMap String Decl := Std.HashMap.emptyWithCapacity facts.size
  for d in facts do
    decls := decls.insert d.name.toString d
  let mut modules := {}
  for m in mods do
    if underAnyRoot roots m then modules := modules.insert (moduleKey m) m
  return { label, env, decls, count, modules,
           counts := #[("matchers", matchers),
             ("declaration ranges", importedCount declRangeExt.toPersistentEnvExtension env)] }

/-- The fields fed by an extension that this side read as empty. -/
def Side.emptyFields (s : Side) : Array String :=
  fedBy.foldl (init := #[]) fun acc (ext, fs) =>
    if s.counts.any (fun (e, n) => e == ext && n == 0) then acc ++ fs else acc

/-- The side with the facts of `fields` left out, as a dump that does not list them: `rs` false,
`l` none. -/
def Decl.without (d : Decl) (fields : Array String) : Decl :=
  { d with rs := d.rs && !fields.contains "rs",
           line := if fields.contains "l" then none else d.line }

def Side.without (s : Side) (fields : Array String) : Side :=
  let s := { s with omitted := s.omitted ++ fields }
  if !fields.contains "rs" && !fields.contains "l" then s else
  { s with decls := s.decls.map fun _ d => d.without fields }

/-- The facts of the declaration `n` if it counts on this side, compared or not. -/
def Side.lookup (s : Side) (roots : Array Name) (n : Name) : IO (Option Decl) := do
  if let some d := s.decls[n.toString]? then return some d
  let some ci := s.env.find? n | return none
  let some m := moduleOf? s.env n | return none
  unless isReasonable n ci && underAnyRoot roots m do return none
  return some ((← runCore s.env (declFacts n ci m)).without s.omitted)

end ApiDiff
