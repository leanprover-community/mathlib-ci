import Std.Data.HashMap
import ApiDiffRender.Json

/-!
# The delta as rendering reads it

The delta's JSON, schema 1, and nothing else, as the Python's `render/view.py` reads it.
Rendering never sees the environments, so what the delta does not carry, the output cannot show.

The delta is untrusted, so it is read strictly: a key the Python requires, or a value of another
type than the one it is used as, stops rendering with the key's name. The Python formats a value
of the wrong type and goes on, or fails at the first use. Keys that rendering does not read
(`links`, an item's `fold` and `by`) are not looked at.
-/

namespace ApiDiff.Render
open Std

/-- The highest schema of the delta this renderer reads, from 1. -/
def deltaSchema : Nat := 1

/-- The severities that put an item in the warning box. -/
def flaggedSeverities : List String := ["warn", "error"]

structure Finding where
  code : String
  severity : String
  data : Array (String × J)
  deriving Inhabited

structure Item where
  cls : String
  name : String
  data : Array (String × J) := #[]
  findings : Array Finding := #[]
  refs : Array String := #[]
  /-- The names that go with this item, by relation, in the delta's order: those Lean made for
  it (`made`), and those of the items folded under it (`sub`). -/
  children : Array (String × Array String) := #[]
  under : Option String := none
  module : Bool := false
  deriving Inhabited

def Item.flagged (it : Item) : Array Finding :=
  it.findings.filter fun f => flaggedSeverities.contains f.severity

def Item.datum? (it : Item) (k : String) : Option J := (it.data.find? (·.1 == k)).map (·.2)

def Item.child (it : Item) (rel : String) : Array String :=
  ((it.children.find? (·.1 == rel)).map (·.2)).getD #[]

/-- A plain rename's deprecation, with nothing of its own to say: listed after every other item
of its class, so that the cap never hides one that says more. -/
def Item.routine (it : Item) : Bool :=
  (it.datum? "routine" |>.map fun
    | .bool b => b
    | .null => false
    | .num s => ((s.splitOn "e").head!.splitOn "E").head!.any fun c => c.isDigit && c != '0'
    | .str s => !s.isEmpty
    | .arr a => !a.isEmpty
    | .obj kvs => !kvs.isEmpty).getD false && it.flagged.isEmpty

/-- Where an item goes in its class: flagged ones first, then those with something to say, then
the routine ones. The Python's `(not flagged, routine)`, as a number that sorts the same. -/
def Item.lead (it : Item) : Nat :=
  (if it.flagged.isEmpty then 2 else 0) + (if it.routine then 1 else 0)

structure ClassView where
  key : String
  title : String
  /-- The shape component; none for noise, which is listed but never shapes the PR. -/
  component : Option String
  style : String
  /-- The words for one and for several, as the headline counts them. -/
  count : String × String

structure Covered where
  what : String
  compared : Bool
  api : Bool

structure Counts where
  base : Nat
  head : Nat
  added : Nat
  removed : Nat

/-- Where a declaration is: its module and line, and the side they are from. -/
structure Loc where
  m : Option String
  l : Option Nat
  side : String

/-- A module's sides, and whether its file is in the diff (none when that is not known). -/
structure ModCtx where
  side : Option String
  changed : Option Bool

structure View where
  coverage : Array Covered
  shape : Array String
  counts : Counts
  /-- Files left out of a side, with the reason, by side. -/
  dropped : Array (String × Array (String × String))
  classes : Array ClassView
  items : Array Item
  listedBy : HashMap String (Array Item)
  locations : HashMap String Loc
  modules : HashMap String ModCtx
  renamed : HashMap String String

/-- A class's items, less those folded under another. -/
def View.listed (v : View) (cls : String) : Array Item := v.listedBy.getD cls #[]

/-- The items with a finding to warn of, in the delta's order. A folded item is among them: a
warning is never folded away. -/
def View.flagged (v : View) : Array Item := v.items.filter fun it => !it.flagged.isEmpty

def View.compared (v : View) (what : String) : Bool :=
  v.coverage.any fun c => c.what == what && c.compared

/-- Whether every part of the API in the coverage was compared. -/
def View.wholeApi (v : View) : Bool :=
  v.coverage.all fun c => !c.api || c.compared

/-- Where a declaration is listed: where it is now, or where it was if it is gone. -/
def View.moduleOf (v : View) (name : String) : String :=
  ((v.locations.get? name).bind (·.m)).getD ""

/-! ## Reading it -/

section Read

private def misshapen (what : String) : Except String α :=
  throw s!"it lacks or misshapes '{what}'"

private def need (j : J) (k : String) : Except String J :=
  match j.get? k with
  | some v => pure v
  | none => misshapen k

private def asStr (what : String) : J → Except String String
  | .str s => pure s
  | _ => misshapen what

private def asNat (what : String) : J → Except String Nat
  | j => match j.nat? with
    | some n => pure n
    | none => misshapen what

private def asBool (what : String) : J → Except String Bool
  | .bool b => pure b
  | _ => misshapen what

private def asArr (what : String) : J → Except String (Array J)
  | .arr a => pure a
  | _ => misshapen what

private def asObj (what : String) : J → Except String (Array (String × J))
  | .obj kvs => pure kvs
  | _ => misshapen what

/-- A key that may be absent; absent and `null` are the same. -/
private def opt (j : J) (k : String) (f : J → Except String α) : Except String (Option α) :=
  match j.get? k with
  | none | some .null => pure none
  | some v => some <$> f v

private def strings (what : String) (j : J) : Except String (Array String) := do
  (← asArr what j).mapM (asStr what)

private def finding (f : J) : Except String Finding := do
  let kvs ← asObj "findings" f
  return {
    code := ← asStr "code" (← need f "code")
    severity := (← opt f "severity" (asStr "severity")).getD ""
    data := kvs.filter fun (k, _) => k != "code" && k != "severity" }

private def item (d : J) : Except String Item := do
  let _ ← asObj "items" d
  return {
    cls := ← asStr "cls" (← need d "cls")
    name := ← asStr "name" (← need d "name")
    data := (← opt d "data" (asObj "data")).getD #[]
    findings := ← ((← opt d "findings" (asArr "findings")).getD #[]).mapM finding
    refs := (← opt d "refs" (strings "refs")).getD #[]
    children := ← ((← opt d "children" (asObj "children")).getD #[]).mapM fun (rel, ns) =>
      return (rel, ← strings "children" ns)
    under := ← opt d "under" (asStr "under")
    module := (← opt d "module" (asBool "module")).getD false }

private def classView (k : String) (c : J) : Except String ClassView := do
  let _ ← asObj "classes" c
  let count ← match ← opt c "count" (strings "count") with
    | none => pure ("", "")
    | some #[one, many] => pure (one, many)
    | some _ => misshapen "count"
  return {
    key := k
    title := ← asStr "title" (← need c "title")
    component := ← match ← need c "component" with
      | .null => pure none
      | j => some <$> asStr "component" j
    style := ← asStr "style" (← need c "style")
    count }

/-- The view of a delta, or why it cannot be rendered. -/
def View.ofJson (d : J) : Except String View := do
  let _ ← asObj "the delta" d
  match (d.get? "schema").bind J.nat? with
  | some n => if n < 1 || n > deltaSchema then
      throw s!"its schema is not one this renderer reads (1 to {deltaSchema})"
  | none => throw s!"its schema is not one this renderer reads (1 to {deltaSchema})"
  let _ ← strings "fields" (← need d "fields")
  let coverage ← ((← opt d "coverage" (asArr "coverage")).getD #[]).mapM fun c => do
    let _ ← asObj "coverage" c
    return {
      what := ← asStr "what" (← need c "what")
      compared := ← asBool "compared" (← need c "compared")
      api := (← opt c "api" (asBool "api")).getD true : Covered }
  let shape ← strings "shape" (← need d "shape")
  let counts ← need d "counts"
  let counts : Counts := {
    base := ← asNat "base" (← need counts "base")
    head := ← asNat "head" (← need counts "head")
    added := ← asNat "added" (← need counts "added")
    removed := ← asNat "removed" (← need counts "removed") }
  let dropped ← ((← opt d "dropped" (asObj "dropped")).getD #[]).mapM fun (side, fs) => do
    return (side, ← (← asArr "dropped" fs).mapM fun f => do
      return (← asStr "file" (← need f "file"), ← asStr "why" (← need f "why")))
  let classes ← (← asObj "classes" (← need d "classes")).mapM fun (k, c) => classView k c
  let items ← (← asArr "items" (← need d "items")).mapM item
  let mut listedBy : HashMap String (Array Item) := {}
  for it in items do
    if it.under.isNone then
      -- Take the class's array out of the map before pushing, so that it is pushed in place.
      let a := listedBy.getD it.cls #[]
      listedBy := listedBy.erase it.cls
      listedBy := listedBy.insert it.cls (a.push it)
  let ctx := (← opt d "context" pure).getD (.obj #[])
  let _ ← asObj "context" ctx
  let mut locations : HashMap String Loc := {}
  for (n, l) in (← opt ctx "locations" (asObj "locations")).getD #[] do
    let _ ← asObj "locations" l
    locations := locations.insert n {
      m := ← opt l "m" (asStr "m")
      l := ← opt l "l" (asNat "l")
      side := ← asStr "side" (← need l "side") }
  let mut modules : HashMap String ModCtx := {}
  for (n, m) in (← opt ctx "modules" (asObj "modules")).getD #[] do
    let _ ← asObj "modules" m
    modules := modules.insert n {
      side := ← opt m "side" (asStr "side")
      changed := ← opt m "changed" (asBool "changed") }
  let mut renamed : HashMap String String := {}
  for (n, r) in (← opt ctx "renamed" (asObj "renamed")).getD #[] do
    renamed := renamed.insert n (← asStr "renamed" r)
  return { coverage, shape, counts, dropped, classes, items, listedBy, locations, modules,
           renamed }

end Read

end ApiDiff.Render
