import Std.Data.HashMap
import ApiDiffRender.Json

/-!
# The delta: what analysis finds, and all that rendering reads

The Python's `core/delta.py`, schema 1, which the renderer (`ApiDiffRender.View`) reads.

* An **item** is one difference, in one class: a declaration or a module, with structured `data`
  that depends on the class, `findings`, and the names it refers to. It holds no sentence; the
  phrasebook writes those.
* A **finding** is a fact worth a reviewer's look, as a code with data. The profile's policy
  gives it a severity once analysis is done.
* A **link** goes from a base name to a head name, with a kind (`same` for a name on both sides).
  Explain makes links; Compare runs on them.
* An item **folded** under another (`under`, with the relation in `fold`) is listed with it, not
  in its class: a sub-declaration under its declaration.
* The **coverage** says, for each thing the profile says a headline can vouch for, whether it was
  compared.
* The **context** is what the comment needs about where things are (`ApiDiff.Engine`).

Every link and item names the step that made it (`by`), so explaining a name is a lookup. The
delta is written as JSON whose objects keep their keys in order: the order of `classes` is the
order of the comment's sections.
-/

namespace ApiDiff.Analysis

open ApiDiff (J)

/-- The delta's format. A renderer reads every version up to its own. -/
def deltaSchema : Nat := 1

structure Finding where
  code : String
  data : Array (String × J) := #[]
  /-- From the profile's policy, at the end. -/
  severity : String := ""
  deriving Inhabited

structure Item where
  cls : String
  name : String
  data : Array (String × J) := #[]
  findings : Array Finding := #[]
  refs : Array String := #[]
  /-- Names with no item of their own that go with this one, by relation: `made`, what Lean made
  for a type whose kind changed. -/
  children : Array (String × Array String) := #[]
  /-- Folded: the name of the item this one is listed under, and by which relation. -/
  under : Option String := none
  fold : Option String := none
  /-- The step that made it. -/
  by_ : String := ""
  /-- The item is a module. -/
  module : Bool := false
  deriving Inhabited

structure Link where
  kind : String
  base : String
  head : String
  /-- The step that made it. -/
  by_ : String
  module : Bool := false
  data : Array (String × J) := #[]
  /-- The item the link's own class gives it, which comparers add findings to (an index into the
  run's items). A `same` link has none: its comparers add items of their own. -/
  item : Option Nat := none
  deriving Inhabited

/-- What rendering needs of a class. -/
structure ClassInfo where
  title : String
  /-- The shape component; none for noise, listed but never shaping the PR. -/
  component : Option String
  style : String
  count : String × String := ("", "")

/-- One entry of the profile's `[coverage]`, and whether it was compared. -/
structure Covered where
  what : String
  compared : Bool
  api : Bool := true

structure Delta where
  /-- The fields compared, sorted. -/
  fields : Array String
  counts : Array (String × Nat)
  /-- Every class with an item, in the order to list them. -/
  classes : Array (String × ClassInfo)
  items : Array Item
  links : Array Link
  /-- The components present, in order. -/
  shape : Array String
  /-- What a headline can vouch for, in the profile's order. -/
  coverage : Array Covered
  /-- What the comment needs about where things are. -/
  context : J

/-! ## As JSON -/

/-- `kvs` with `k` set to `v`: in its place if it is there, as a Python `dict` keeps it, and last
otherwise. -/
def setKey (kvs : Array (String × α)) (k : String) (v : α) : Array (String × α) :=
  match kvs.findIdx? (·.1 == k) with
  | some i => kvs.set! i (k, v)
  | none => kvs.push (k, v)

def strs (xs : Array String) : J := .arr (xs.map .str)

def optStr : Option String → J
  | some s => .str s
  | none => .null

def num (n : Nat) : J := .num (toString n)

/-- What is folded under each item, by relation, in the order of the items: keyed by the name
and whether the folded item is a module, as the Python's `Delta.under` is. -/
def underIndex (items : Array Item) : Std.HashMap (String × Bool) (Array (String × Array String)) :=
  items.foldl (init := {}) fun idx it =>
    match it.under with
    | none => idx
    | some u =>
      let rels := idx.getD (u, it.module) #[]
      let rel := it.fold.getD ""
      let names := ((rels.find? (·.1 == rel)).map (·.2)).getD #[]
      idx.insert (u, it.module) (setKey rels rel (names.push it.name))

def Finding.toJ (f : Finding) : J :=
  .obj <| f.data.foldl (init := #[("code", .str f.code), ("severity", .str f.severity)])
    fun kvs (k, v) => setKey kvs k v

def Item.toJ (it : Item) (folded : Array (String × Array String)) : J := Id.run do
  let mut kvs : Array (String × J) := #[("cls", .str it.cls), ("name", .str it.name)]
  if it.module then kvs := kvs.push ("module", .bool true)
  if !it.data.isEmpty then kvs := kvs.push ("data", .obj it.data)
  if !it.findings.isEmpty then kvs := kvs.push ("findings", .arr (it.findings.map (·.toJ)))
  if !it.refs.isEmpty then kvs := kvs.push ("refs", strs it.refs)
  let children := folded.foldl (init := it.children) fun cs (rel, ns) => setKey cs rel ns
  if !children.isEmpty then
    kvs := kvs.push ("children", .obj (children.map fun (rel, ns) => (rel, strs ns)))
  if let some u := it.under then
    kvs := kvs ++ #[("under", .str u), ("fold", optStr it.fold)]
  return .obj (kvs.push ("by", .str it.by_))

def Link.toJ (l : Link) : J := Id.run do
  let mut kvs : Array (String × J) :=
    #[("kind", .str l.kind), ("base", .str l.base), ("head", .str l.head), ("by", .str l.by_)]
  if l.module then kvs := kvs.push ("module", .bool true)
  if !l.data.isEmpty then kvs := kvs.push ("data", .obj l.data)
  return .obj kvs

def ClassInfo.toJ (c : ClassInfo) : J := Id.run do
  let mut kvs : Array (String × J) :=
    #[("title", .str c.title), ("component", optStr c.component), ("style", .str c.style)]
  if c.component.isSome then kvs := kvs.push ("count", strs #[c.count.1, c.count.2])
  return .obj kvs

/-- The delta as the Python's `Delta.to_json` writes it. Every file a dump left out is gone with
the dumps, so `dropped` is empty. -/
def Delta.toJ (d : Delta) : J :=
  let idx := underIndex d.items
  .obj #[
    ("schema", num deltaSchema),
    ("fields", strs d.fields),
    ("coverage", .arr <| d.coverage.map fun c =>
      .obj (#[("what", .str c.what), ("compared", .bool c.compared)] ++
        if c.api then #[] else #[("api", .bool false)])),
    ("shape", strs d.shape),
    ("counts", .obj (d.counts.map fun (k, n) => (k, num n))),
    ("dropped", .obj #[]),
    ("classes", .obj (d.classes.map fun (k, c) => (k, c.toJ))),
    ("links", .arr <| (d.links.filter (·.kind != "same")).map (·.toJ)),
    ("items", .arr <| d.items.map fun it => it.toJ (idx.getD (it.name, it.module) #[])),
    ("context", d.context)]

end ApiDiff.Analysis
