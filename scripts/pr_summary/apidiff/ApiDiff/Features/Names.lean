import ApiDiff.Engine

/-!
# Names: which declarations and modules are gone, new or moved, and what kind each is

The Python's `features/names.py`. Always on: every other feature builds on it. Its facts are
`Decl`'s (`ApiDiff.Sides`): `k`, `m` and `rs` compared, `l` a location.

* **Prepare.** What Lean made for an inductive type whose kind changed (`rec`, `casesOn`, a
  constructor's `injEq`, …) is claimed with the type: no one writes those names, so they go with
  its change of kind, neither removed nor added (`kinds_changed`).
* **The `aux` slot.** A removed name that was realised on demand (`rs`: `foo.eq_1`) is listed as
  noise.
* **The `leftovers` slot.** What no feature explained is `removed`, `added` or `mod-removed`; an
  added name realised on demand is `aux`. A sub-declaration of a removed or added declaration
  (`Foo.mk` of `Foo`) is folded under it. New modules are left for the rollup.
* **Compare,** on `same` links: `kind` and `moved`, or `aux` for a name realised on demand that
  moved.
* **Rollup.** A new module that only receives moved declarations is `mod-split`, the other half of
  a split; any other is `mod-added`.

Names are handled as the strings the delta lists, split at their last `.` as the Python splits
them.
-/

namespace ApiDiff.Features.Names

open ApiDiff ApiDiff.Analysis

/-- The last component: `Foo.Bar.baz` ↦ `baz`. -/
def short (n : String) : String := (n.splitOn ".").getLast!

/-- All but the last component: `Foo.Bar.baz` ↦ `Foo.Bar`, and `baz` ↦ ``. -/
def nameSpace (n : String) : String :=
  let parts := n.splitOn "."
  if parts.length ≤ 1 then "" else ".".intercalate parts.dropLast

/-- The nearest proper prefix of `n` that is in `names`: `Foo.mk` belongs to `Foo`. -/
partial def ancestorIn (n : String) (names : Std.HashSet String) : Option String :=
  if !n.contains '.' then none else
  let p := nameSpace n
  if names.contains p then some p else ancestorIn p names

/-- The names Lean makes for an inductive type `I`, as `I.rec`: every suffix that hangs off an
inductive type in all of Mathlib (at mathlib4 `d3b6d8f438c`) and is never written by hand. -/
def inductiveMade : Array String := #["rec", "recOn", "casesOn", "below", "brecOn", "noConfusion",
  "noConfusionType", "ctorIdx", "ctorElim", "ctorElimType"]

/-- And for each of its constructors `I.c`, as `I.c.inj`. -/
def constructorMade : Array String := #["inj", "injEq", "hinj", "noConfusion", "sizeOf_spec", "elim"]

/-- A nested inductive type adds `rec_1`, `below_1`, …: `(?:rec|below|brecOn)_\d+`. -/
def nestedMade (s : String) : Bool :=
  ["rec_", "below_", "brecOn_"].any fun p =>
    s.startsWith p && s.length > p.length && (s.drop p.length).all Char.isDigit

def kindOf (side : Side) (n : String) : Option String := (side.decls[n]?).map (·.kind)

/-- The inductive type on `side` that Lean made `n` for, if it did: `Foo` for `Foo.rec` and for
`Foo.mk.injEq`. -/
def madeFor (n : String) (side : Side) : Option String :=
  let p := nameSpace n
  let s := short n
  match kindOf side p with
  | some "ind" => if inductiveMade.contains s || nestedMade s then some p else none
  | some "ctor" =>
    if constructorMade.contains s && kindOf side (nameSpace p) == some "ind" then some (nameSpace p)
    else none
  | _ => none

def kindChanged (r : Run) (n : String) : Bool :=
  match kindOf r.base n, kindOf r.head n with
  | some b, some h => b != h
  | _, _ => false

def classes : Array Cls := #[
  { key := "removed", title := "removed or renamed", component := some "removals", rank := 0,
    count := ("removal or rename", "removals or renames"),
    fuller := some (#["dep", "rs"], "removed or renamed without deprecation",
      ("removal or rename without deprecation", "removals or renames without deprecation")) },
  { key := "mod-removed", title := "modules deleted", component := some "removals", rank := 20,
    count := ("module deleted", "modules deleted"),
    fuller := some (#["dm"], "modules deleted without `deprecated_module`",
      ("module deleted", "modules deleted")) },
  { key := "added", title := "new declarations", component := some "additions", rank := 120,
    count := ("new declaration", "new declarations") },
  { key := "mod-added", title := "new modules", component := some "additions", rank := 130,
    count := ("new module", "new modules") },
  { key := "mod-split", title := "new modules made of moved declarations", component := some "moves",
    rank := 140, count := ("module split off", "modules split off") },
  { key := "moved", title := "moved to another module", component := some "moves", rank := 150,
    count := ("move", "moves"), style := "by-module-pair" },
  { key := "kind", title := "kind changed", component := some "kind changes", rank := 160,
    count := ("change of kind", "changes of kind") },
  { key := "aux", title := "auxiliary declarations realised on demand", component := none,
    rank := 230, style := "noise" }]

/-- The feature, with its own state: what Lean made for each type whose kind changed. -/
def make : IO Feature := do
  -- Type ↦ the names Lean made for it, claimed with it.
  let made ← IO.mkRef (#[] : Array (String × Array String))
  let step (name : String) (phase : Phase) (needs : Array String) (body : Body)
      (slot : Option Slot := none) : Step :=
    { feature := "names", name, phase, slot, needs, body }

  /- The names Lean made for an inductive type that is one on one side only, by that type, claimed
  with it. A structure made an abbreviation loses its `rec`, `casesOn`, … and its constructor's
  `inj`, …: mathlib4 `d3b6d8f438c` made `NumberField.InfinitePlace.Completion` an abbreviation,
  and lost 10 names so. -/
  let kindsChanged := step "kinds_changed" .prepare #["k"] <| .onRun fun r => do
    for (pool, side) in [(Pool.removed, r.base), (Pool.added, r.head)] do
      for n in ← r.pool pool do
        if let some i := madeFor n side then
          if kindChanged r i then
            made.modify fun m => setKey m i ((((m.find? (·.1 == i)).map (·.2)).getD #[]).push n)
            r.claim pool n

  /- A removed name realised on demand: made again wherever a proof needs it. -/
  let removedAux := step "removed_aux" .explain #["rs"] (slot := some .aux) <| .onRun fun r => do
    for n in ← r.pool .removed do
      if (r.base.decls[n]?.map (·.rs)).getD false then
        let _ ← r.item { cls := "aux", name := n, data := #[("change", .str "removed")] }
        r.claim .removed n

  /- What no feature explained. A sub-declaration of a removed declaration, whatever explained
  that one, is folded under it; of an added declaration, only under one that is itself left
  over. -/
  let leftovers := step "leftovers" .explain #[] (slot := some .leftovers) <| .onRun fun r => do
    let madeNames : Std.HashSet String :=
      (← made.get).foldl (init := {}) fun s (_, ns) => ns.foldl (·.insert ·) s
    let gone : Std.HashSet String :=
      r.removed.fold (init := {}) fun s n => if madeNames.contains n then s else s.insert n
    for n in ← r.pool .removed do
      let p := ancestorIn n gone
      let _ ← r.item { cls := "removed", name := n, under := p, fold := p.map fun _ => "sub" }
      r.claim .removed n
    let fresh : Std.HashSet String := (← r.pool .added).foldl (init := {}) fun s a =>
      if (r.head.decls[a]?.map (·.rs)).getD false then s else s.insert a
    for a in sorted fresh do
      let p := ancestorIn a fresh
      let _ ← r.item { cls := "added", name := a, under := p, fold := p.map fun _ => "sub" }
      r.claim .added a
    for a in ← r.pool .added do
      let _ ← r.item { cls := "aux", name := a, data := #[("change", .str "added")] }
      r.claim .added a
    for m in ← r.pool .modRemoved do
      let _ ← r.item { cls := "mod-removed", name := m, module := true }
      r.claim .modRemoved m

  /- Listed, not flagged, with what Lean made for its old or new kind. A constructor whose type
  changed kind with it is not listed again. -/
  let kind := step "kind" .compare #["k"] <| .onLink #["same"] false fun o => do
    let n := o.link.head
    let (some bk, some hk) := (kindOf o.run.base n, kindOf o.run.head n) | return
    if bk == hk || ((bk == "ctor" || hk == "ctor") && kindChanged o.run (nameSpace n)) then return
    let m := ((← made.get).find? (·.1 == n)).map (·.2)
    o.emit "kind" #[("from", .str bk), ("to", .str hk)]
      (children := match m with | some ns => if ns.isEmpty then #[] else #[("made", ns)] | none => #[])

  /- `moved`; or `aux` for a name realised on demand, which is made in the first module that needs
  it, and so follows the proofs that use it, not the source. -/
  let moved := step "moved" .compare #["m"] <| .onLink #["same"] false fun o => do
    let (some b, some h) := (o.run.base.decls[o.link.base]?, o.run.head.decls[o.link.head]?)
      | return
    if b.module == h.module then return
    if b.rs && h.rs then
      o.emit "aux" #[("change", .str "moved"), ("from", .str b.module), ("to", .str h.module)]
        (refs := #[h.module, b.module])
    else
      o.emit "moved" #[("from", .str b.module), ("to", .str h.module)]
        (refs := #[b.module, h.module])

  /- A new module that only receives moved declarations is the other half of a split. -/
  let newModules := step "new_modules" .rollup #[] <| .onRun fun r => do
    let count (cls : String) : IO (Std.HashMap String Nat) := do
      return (← r.listed cls).foldl (init := {}) fun c it =>
        match r.head.decls[it.name]? with
        | some d => c.insert d.module (c.getD d.module 0 + 1)
        | none => c
    let movedInto ← count "moved"
    let fresh ← count "added"
    for m in ← r.pool .modAdded do
      let k := movedInto.getD m 0
      if k > 0 && fresh.getD m 0 == 0 then
        let _ ← r.item { cls := "mod-split", name := m, data := #[("moved_in", num k)],
                         module := true }
      else
        let _ ← r.item { cls := "mod-added", name := m, module := true }

  return {
    name := "names"
    fields := #["k", "m", "rs"]
    classes
    components := #[("removals", 0), ("additions", 50), ("moves", 60), ("kind changes", 70)]
    steps := #[kindsChanged, removedAux, leftovers, kind, moved, newModules] }

end ApiDiff.Features.Names
