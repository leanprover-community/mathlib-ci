import ApiDiff.Delta
import ApiDiff.Sides
import ApiDiff.Profile

/-!
# The engine: both sides in, a delta out, in phases

The Python's `core/engine.py` and `core/feature.py`, on the two environments rather than two
dumps (`ARCHITECTURE.md` in the prototype, *The phases*).

1. **Prepare.** Split the names into removed, added and kept, for declarations and modules; link
   every kept name `same`. Removed and added names make the *pool*. Then the features' prepare
   steps.
2. **Explain.** Claimers run slot by slot (`Slot`). A claimer that explains a name takes it from
   the pool, and makes links and items. What is left at the end is gone or new: the `leftovers`
   slot lists it.
3. **Compare.** Each comparer runs on the links of the kinds it names. On a `same` link it runs
   only where the facts differ outside the location fields.
4. **Rollup.** Items made from other items, such as new modules from the moves into them.
5. **Annotate.** Findings and data added to items that exist.
6. **Fold.** Items regrouped under others.
7. **Summarise.** The counts, the shape, and the coverage: which of the profile's `[coverage]`
   were compared, less any a feature could not vouch for; then the profile's policy gives each
   finding a severity.

Names run in sorted order and features in the profile's order, so the same sides always give the
same delta. Analysis writes no sentence and reads no severity.

**A feature** is a value made at setup, holding its own state. Its steps name the fields they
need, and a step is skipped unless both sides are compared on all of them: only the gate turns a
field off (`Side.emptyFields`). A feature that reads another's facts takes that feature as an
argument, so the type checker orders them; the Python checked declared reads and writes instead.
-/

namespace ApiDiff.Analysis

open Lean ApiDiff

/-- Explain's slots, in order. Only claimers take names from the pool, and only here. -/
inductive Slot where
  | aux | deprecations | pairing | leftovers
  deriving BEq

def Slot.all : Array Slot := #[.aux, .deprecations, .pairing, .leftovers]

/-- The phases with steps, in order. -/
inductive Phase where
  | prepare | explain | compare | rollup | annotate | fold | summarise
  deriving BEq

def Phase.all : Array Phase := #[.prepare, .explain, .compare, .rollup, .annotate, .fold, .summarise]

/-- The pools of names no step has explained yet. -/
inductive Pool where
  | removed | added | modRemoved | modAdded

structure Pools where
  removed : Std.HashSet String := {}
  added : Std.HashSet String := {}
  modRemoved : Std.HashSet String := {}
  modAdded : Std.HashSet String := {}

def Pools.get (p : Pools) : Pool → Std.HashSet String
  | .removed => p.removed | .added => p.added
  | .modRemoved => p.modRemoved | .modAdded => p.modAdded

def Pools.erase (p : Pools) (pool : Pool) (n : String) : Pools :=
  match pool with
  | .removed => { p with removed := p.removed.erase n }
  | .added => { p with added := p.added.erase n }
  | .modRemoved => { p with modRemoved := p.modRemoved.erase n }
  | .modAdded => { p with modAdded := p.modAdded.erase n }

def sortStrings (xs : Array String) : Array String := xs.qsort (· < ·)

def sorted (s : Std.HashSet String) : Array String := sortStrings s.toArray

/-- One analysis: what the steps read and add to. -/
structure Run where
  base : Side
  head : Side
  roots : Array Name
  /-- The fields compared. -/
  fields : Array String
  /-- Every name gone or new. -/
  removed : Std.HashSet String
  added : Std.HashSet String
  modsRemoved : Std.HashSet String
  modsAdded : Std.HashSet String
  pools : IO.Ref Pools
  links : IO.Ref (Array Link)
  items : IO.Ref (Array Item)
  /-- The step running, as `feature.step`; empty between steps. -/
  step : IO.Ref String

namespace Run

/-- Were the two sides compared on all of `fs`? -/
def has (r : Run) (fs : Array String) : Bool := fs.all r.fields.contains

def pool (r : Run) (p : Pool) : IO (Array String) := return sorted ((← r.pools.get).get p)

def inPool (r : Run) (p : Pool) (n : String) : IO Bool := return ((← r.pools.get).get p).contains n

def claim (r : Run) (p : Pool) (n : String) : IO Unit := r.pools.modify (·.erase p n)

/-- Adds an item, made by the running step. Returns its index. -/
def item (r : Run) (it : Item) : IO Nat := do
  let by_ ← r.step.get
  r.items.modifyGet fun its => (its.size, its.push { it with by_ })

def link (r : Run) (lk : Link) : IO Nat := do
  let s ← r.step.get
  r.links.modifyGet fun ls => (ls.size, ls.push { lk with by_ := if s.isEmpty then "prepare" else s })

/-- A class's items, less those folded under another. -/
def listed (r : Run) (cls : String) : IO (Array Item) :=
  return (← r.items.get).filter fun it => it.cls == cls && it.under.isNone

/-- Do the facts agree outside the location fields? A module has no fields compared yet. -/
def same (r : Run) (lk : Link) : Bool :=
  lk.module || match r.base.decls[lk.base]?, r.head.decls[lk.head]? with
    | some b, some h => b.kind == h.kind && b.module == h.module && b.rs == h.rs
    | _, _ => false

end Run

/-- What a comparer adds to, for one link. -/
structure Out where
  run : Run
  link : Link

/-- An item of the comparer's own class, for a `same` link. -/
def Out.emit (o : Out) (cls : String) (data : Array (String × J) := #[])
    (refs : Array String := #[]) (children : Array (String × Array String) := #[]) : IO Unit := do
  let _ ← o.run.item { cls, name := o.link.head, data, refs, children, module := o.link.module }

/-- A finding on the link's item. -/
def Out.find (o : Out) (code : String) (data : Array (String × J) := #[]) : IO Unit := do
  let some i := o.link.item | throw <| .userError "a `same` link has no item to add findings to"
  o.run.items.modify fun its => its.modify i fun it =>
    { it with findings := it.findings.push { code, data } }

inductive Body where
  /-- Every phase but Compare and Summarise. -/
  | onRun (f : Run → IO Unit)
  /-- Compare: on each link of these kinds, of modules or of declarations. -/
  | onLink (kinds : Array String) (modules : Bool) (f : Out → IO Unit)
  /-- Summarise: the coverage the step could not vouch for although its fields were compared, by
  the names in the profile's `[coverage]`. -/
  | summary (f : Run → IO (Array String))

structure Step where
  feature : String
  name : String
  phase : Phase
  slot : Option Slot := none
  /-- The fields it needs compared; it is skipped otherwise. -/
  needs : Array String := #[]
  body : Body

def Step.qualname (s : Step) : String := s!"{s.feature}.{s.name}"

structure Cls where
  key : String
  title : String
  /-- The shape component its items make; none for noise, listed and never shaping the PR. -/
  component : Option String
  /-- Where it is listed: lower first. The Python's ranks, so that each feature places its own
  classes without naming the others'. -/
  rank : Nat
  /-- How the headline counts its items: one, and more than one. Noise is never counted. -/
  count : String × String := ("", "")
  /-- How rendering lays out its section. -/
  style : String := "list"
  /-- Fuller words, used when every field named is compared: the fields, the title, and the
  count words. -/
  fuller : Option (Array String × String × (String × String)) := none

/-- The title and count words for the fields compared. -/
def Cls.words (c : Cls) (fields : Array String) : String × (String × String) :=
  match c.fuller with
  | some (fs, title, count) => if fs.all fields.contains then (title, count) else (c.title, c.count)
  | none => (c.title, c.count)

structure Feature where
  name : String
  /-- The fields it compares, which the gate may turn off. -/
  fields : Array String
  classes : Array Cls := #[]
  /-- Shape components, with their ranks, as for classes. -/
  components : Array (String × Nat) := #[]
  steps : Array Step := #[]

/-- Every step, in the order it runs: by phase, by slot in Explain, then in the profile's order of
features and the order of registration. -/
def ordered (features : Array Feature) : Array Step :=
  let steps := features.flatMap (·.steps)
  Phase.all.flatMap fun ph =>
    let here := steps.filter (·.phase == ph)
    if ph == .explain then Slot.all.flatMap fun sl => here.filter (·.slot == some sl) else here

/-- Stops unless the features fit together: no class or field declared twice. -/
def checkFeatures (features : Array Feature) : Except String Unit := do
  let mut fields : Array (String × String) := #[]
  let mut classes : Array (String × String) := #[]
  for f in features do
    for k in f.fields do
      if let some (_, g) := fields.find? (·.1 == k) then
        throw s!"{f.name} and {g} both declare {k}"
      fields := fields.push (k, f.name)
    for c in f.classes do
      if let some (_, g) := classes.find? (·.1 == c.key) then
        throw s!"{f.name} and {g} both declare the class {c.key}"
      classes := classes.push (c.key, f.name)

/-! ## The context -/

/-- A module's file, as the diff names it. -/
def modulePath (m : Name) : String :=
  "/".intercalate (m.components.map (·.toString (escape := false))) ++ ".lean"

/-- Deleted module ↦ the new module the diff most likely shows it renamed to.

GitHub pairs a deleted file with an added one whose contents are mostly the same, and files the
pair under the new path, so the old path has no anchor. The declarations stand in for the
contents: a deleted module is taken as renamed to the new module that received more than half of
its declarations. On a tie, the module first reached in name order. -/
def renamedModules (r : Run) : Array (String × String) := Id.run do
  let mut total : Std.HashMap String Nat := {}
  -- Deleted module ↦ new module ↦ how many, in the order first reached.
  let mut into : Std.HashMap String (Array (String × Nat)) := {}
  let gone := r.base.decls.fold (init := #[]) fun a n d =>
    if r.modsRemoved.contains d.module then a.push n else a
  for n in sortStrings gone do
    let some b := r.base.decls[n]? | continue
    total := total.insert b.module (total.getD b.module 0 + 1)
    let some h := r.head.decls[n]? | continue
    unless r.modsAdded.contains h.module do continue
    let c := into.getD b.module #[]
    let k := ((c.find? (·.1 == h.module)).map (·.2)).getD 0
    into := into.insert b.module (setKey c h.module (k + 1))
  let mut out : Array (String × String) := #[]
  for m in sorted (into.fold (init := {}) fun s k _ => s.insert k) do
    let c := into.getD m #[]
    -- The most, and the first of those reached on a tie, as `Counter.most_common` gives it.
    let best : Option (String × Nat) := c.foldl (init := none) fun best (d, k) =>
      match best with
      | some (_, bk) => if k > bk then some (d, k) else best
      | none => some (d, k)
    let some (dst, k) := best | continue
    if 2 * k > total.getD m 0 && !out.any (·.2 == dst) then out := out.push (m, dst)
  return out

/-- What the comment needs about where things are.

* `locations`: for every declaration an item lists or refers to, its module and line, and the
  side they are from: the head's for a name on both sides.
* `modules`: for every module an item lists or refers to, and every module of a location, the
  sides it is on, and whether its file is in the diff (`changed`): null when that is not known.
* `renamed`: deleted module ↦ the new module the diff most likely shows it renamed to. -/
def context (r : Run) (items : Array Item) (changed : Option (Std.HashSet String)) : IO J := do
  let mut locations : Array (String × J) := #[]
  let mut located : Std.HashSet String := {}
  let mut mods : Std.HashSet String := {}
  for it in items do
    let mut names := #[it.name] ++ it.refs ++ it.children.flatMap (·.2)
    if it.module then
      mods := mods.insert it.name
      names := names.extract 1 names.size
    for n in names do
      let modB := r.base.modules[n]?
      let modH := r.head.modules[n]?
      if modB.isSome || modH.isSome then mods := mods.insert n
      if located.contains n then continue
      -- A declaration named as a module, which an item refers to only as a module, is found
      -- through the environments: it need not be in a compared module.
      let found ← match r.head.decls[n]?, r.base.decls[n]? with
        | some d, _ => pure (some (d, "head"))
        | none, some d => pure (some (d, "base"))
        | none, none => match modH.orElse fun _ => modB with
          | none => pure none
          | some m => do
            if let some d ← r.head.lookup r.roots m then pure (some (d, "head"))
            else if let some d ← r.base.lookup r.roots m then pure (some (d, "base"))
            else pure none
      if let some (d, side) := found then
        located := located.insert n
        mods := mods.insert d.module
        locations := locations.push (n, .obj #[("m", .str d.module),
          ("l", match d.line with | some l => num l | none => .null), ("side", .str side)])
  let modules := (sorted mods).map fun m =>
    let b := r.base.modules[m]?
    let h := r.head.modules[m]?
    let side := match b, h with
      | some _, some _ => some "both" | some _, none => some "base"
      | none, some _ => some "head" | none, none => none
    let ch : J := match side, changed, h.orElse fun _ => b with
      | none, _, _ => .null
      | some "both", some files, some name => .bool (files.contains (modulePath name))
      | some "both", _, _ => .null
      | _, _, _ => .bool true
    (m, J.obj #[("side", optStr side), ("changed", ch)])
  return .obj #[("locations", .obj locations), ("modules", .obj modules),
    ("renamed", .obj ((renamedModules r).map fun (a, b) => (a, .str b)))]

/-! ## Analysis -/

/-- The keys of `a` that `b` lacks. -/
def minus (a : Std.HashMap String α) (b : Std.HashMap String β) : Std.HashSet String :=
  a.fold (init := {}) fun s k _ => if b.contains k then s else s.insert k

/-- Sorted by rank, and in the given order on a tie (the second component, distinct), as
Python's stable sort leaves them. -/
def byRank (xs : Array (Nat × Nat × α)) : Array α :=
  (xs.qsort fun (r₁, i₁, _) (r₂, i₂, _) => r₁ < r₂ || (r₁ == r₂ && i₁ < i₂)).map (·.2.2)

/-- The fields both sides are compared on: those the features declare, less those fed by an
extension that either side read as empty. -/
def comparable (features : Array Feature) (base head : Side) : Array String :=
  let off := base.emptyFields ++ head.emptyFields
  sortStrings <| (features.flatMap (·.fields)).filter (!off.contains ·)

/-- Classify every difference between the two sides. `changed` is the diff's files, if known. -/
def analyse (base head : Side) (roots : Array Name) (features : Array Feature) (profile : Profile)
    (changed : Option (Std.HashSet String)) : IO Delta := do
  IO.ofExcept <| (checkFeatures features).mapError (s!"the features: " ++ ·)
  let fields := comparable features base head
  -- A compared field left out on one side is left out on both; a location field, on its side.
  let base := base.without (base.emptyFields ++ head.emptyFields.filter fields.contains)
  let head := head.without (head.emptyFields ++ base.emptyFields.filter fields.contains)
  let removed := minus base.decls head.decls
  let added := minus head.decls base.decls
  let modsRemoved := minus base.modules head.modules
  let modsAdded := minus head.modules base.modules
  let r : Run := {
    base, head, roots, fields, removed, added, modsRemoved, modsAdded
    pools := ← IO.mkRef { removed, added, modRemoved := modsRemoved, modAdded := modsAdded }
    links := ← IO.mkRef #[], items := ← IO.mkRef #[], step := ← IO.mkRef "" }
  for n in sortStrings (base.decls.fold (init := #[]) fun a k _ =>
      if head.decls.contains k then a.push k else a) do
    let _ ← r.link { kind := "same", base := n, head := n, by_ := "" }
  for m in sortStrings (base.modules.fold (init := #[]) fun a k _ =>
      if head.modules.contains k then a.push k else a) do
    let _ ← r.link { kind := "same", base := m, head := m, by_ := "", module := true }

  let mut gaps : Array String := #[]
  for s in ordered features do
    unless r.has s.needs do continue
    r.step.set s.qualname
    match s.body with
    | .onRun f => f r
    | .onLink kinds modules f =>
      for lk in ← r.links.get do
        unless kinds.contains lk.kind && lk.module == modules do continue
        if lk.kind == "same" && r.same lk then continue
        f { run := r, link := lk }
    | .summary f => gaps := gaps ++ (← f r)
    r.step.set ""

  let mut infos : Array (String × Nat × ClassInfo) := #[]
  let mut components : Array (String × Nat) := #[]
  for f in features do
    components := components ++ f.components
    for c in f.classes do
      let (title, count) := c.words fields
      infos := infos.push (c.key, c.rank, { title, component := c.component, style := c.style, count })
  let items ← r.items.get
  let present : Std.HashSet String :=
    items.foldl (init := {}) fun s it => if it.under.isNone then s.insert it.cls else s
  let classes := byRank ((infos.mapIdx fun i (k, rk, c) => (rk, i, (k, c))).filter
    fun (_, _, k, _) => present.contains k)
  let rankOf (k : String) (table : Array (String × Nat)) : Nat :=
    ((table.find? (·.1 == k)).map (·.2)).getD 1000000
  let shape := byRank <| (classes.foldl (init := #[]) fun acc (_, c) => match c.component with
      | some comp => if acc.contains comp then acc else acc.push comp
      | none => acc).mapIdx fun i comp => (rankOf comp components, i, comp)
  let classRanks := infos.map fun (k, rk, _) => (k, rk)
  let items := byRank (items.mapIdx fun i it => (rankOf it.cls classRanks, i, it))
  let items := items.map fun it =>
    { it with findings := it.findings.map fun f => { f with severity := profile.severity f.code } }
  let mut coverage : Array Covered := profile.coverage.map fun c =>
    { what := c.what, compared := r.has c.fields && !gaps.contains c.what, api := c.api }
  for g in gaps do
    unless coverage.any (·.what == g) do coverage := coverage.push { what := g, compared := false }
  return {
    fields, classes, items, shape, coverage
    counts := #[("base", base.count), ("head", head.count), ("removed", removed.size),
      ("added", added.size)]
    links := ← r.links.get
    context := ← context r items changed }

end ApiDiff.Analysis
